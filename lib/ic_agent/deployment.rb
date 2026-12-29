# frozen_string_literal: true

require_relative 'wasm'
require 'digest'

module IcAgent
  class Deployment
    Plan = Data.define(:path, :target, :store, :mode, :persistence, :hashes, :module_hash)
    Result = Data.define(:request_id, :module_hash, :history)

    class CancellationCheckFailed < AgentError; end
    private_constant :CancellationCheckFailed

    # Compute the remaining budget after Candid encoding, just before signing.
    class TimedManagement < Standards::Management
      def initialize(agent, cancelled, &remaining)
        super(agent)
        @remaining = remaining
        @cancelled = cancelled
      end

      private

      def submission_options
        seconds = @remaining.call
        options = seconds ? { timeout: seconds } : {}
        options[:cancelled] = @cancelled if @cancelled
        options
      end
    end
    private_constant :TimedManagement

    def initialize(agent, target, store: nil)
      # Keep one caller and trust configuration across all stages.
      @agent = agent.clone(freeze: false)
      raise ArgumentError, 'Deployment requires verified queries' unless @agent.verify_query_signatures?

      @target = Principal.from_str(target).to_str.freeze
      @store = store.nil? ? @target : Principal.from_str(store).to_str.freeze
    end

    def plan(path, mode: :install, persistence: nil)
      raise ArgumentError, 'Expected install or upgrade' unless %i[install upgrade].include?(mode)

      unless persistence.nil? || (mode == :upgrade && %i[keep replace].include?(persistence))
        raise ArgumentError, 'Invalid upgrade persistence'
      end

      path = File.expand_path(path).freeze
      hashes = []
      digest = Digest::SHA256.new
      File.open(path, 'rb') do |io|
        raise ArgumentError, 'Expected a regular Wasm file up to 100 MiB' unless io.stat.file? && io.size <= (100 << 20)

        Wasm.check(io)
        io.rewind
        chunk = String.new(encoding: Encoding::BINARY)
        while io.read(1 << 20, chunk)
          raise ArgumentError, 'Too many chunks' if hashes.size >= 100

          hashes << Digest::SHA256.digest(chunk).freeze
          digest.update(chunk)
        end
      end
      Plan.new(path, @target, @store, mode, persistence, hashes.freeze, digest.digest.freeze)
    end

    def execute(plan, arg: ''.b, timeout: nil, cancelled: nil, &audit)
      unless timeout.nil? || (timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout >= 0)
        raise ArgumentError, 'Invalid deployment timeout'
      end
      raise ArgumentError, 'Expected cancellation callback' unless cancelled.nil? || cancelled.respond_to?(:call)

      dup.run(plan, arg, timeout, cancelled, audit)
    end

    protected

    def run(plan, arg, timeout, cancelled, audit)
      @deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout if timeout
      @cancelled = cancellation_check(cancelled) if cancelled
      @management = TimedManagement.new(@agent, @cancelled) { remaining }
      raise ArgumentError, 'Invalid plan' unless plan.instance_of?(Plan)

      checked = bounded_read { self.plan(plan.path, mode: plan.mode, persistence: plan.persistence) }
      raise ArgumentError, 'Invalid plan' unless checked == plan

      plan = checked
      raise ArgumentError, 'Expected binary argument' unless arg.is_a?(String) && arg.encoding == Encoding::BINARY

      arg = arg.dup.freeze
      check_subnets if @store != @target
      upload(plan, audit)
      before = history.fetch('total_num_changes')
      receipt = submit(:install_chunked_code, @target, audit) do
        @management.install_chunked_code(@target, hashes: plan.hashes, module_hash: plan.module_hash,
                                         store: @store, mode: plan.mode, persistence: plan.persistence, arg: arg)
      end
      wait_for_reply(receipt, 0)
      verify_install(plan, receipt.request_id, before, arg)
    end

    private

    def cancellation_check(callback)
      lambda do
        callback.call
      rescue StandardError => e
        raise CancellationCheckFailed.new('Cancellation check failed', cause_class: e.class), cause: nil
      end
    end

    def remaining
      raise TimeoutError, 'Deployment cancelled' if @cancelled&.call
      return unless @deadline

      seconds = @deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      raise TimeoutError, 'Deployment deadline reached' unless seconds.positive?

      seconds
    end

    # Only interrupt local preflight and reads. Agent owns write timeouts
    # and preserves the original request ID if the outcome is uncertain.
    def bounded_read
      result = Timeout.timeout(remaining) { yield }
      remaining
      result
    rescue Timeout::Error
      raise TimeoutError, 'Deployment deadline reached', cause: nil
    end

    def check_subnets
      subnets = [@target, @store].map do |id|
        cert = bounded_read { @agent.read_state_raw(id, [['time']]) }
        Certificate.delegation(cert)&.fetch('subnet_id')
      end
      raise VerificationError, 'Chunk store is on a different subnet' unless subnets.uniq.size == 1
    end

    def submit(method, route, audit)
      sender = @agent.get_principal.to_str
      begin
        receipt = yield
      rescue Error => e
        begin
          audit&.call(method, sender, route, e.request_id) if e.request_id
        rescue StandardError
          # Preserve the original submission error and recovery ID.
          raise e, cause: nil
        end
        raise
      end
      begin
        audit&.call(method, sender, route, receipt.request_id)
      rescue StandardError => e
        raise UnknownOutcomeError.new('Receipt recording failed', request_id: receipt.request_id,
                                      cause_class: e.class), cause: nil
      end
      receipt
    end

    # The generic Agent also supports raw responses. These management
    # methods always require Candid, including an empty tuple for installs.
    def wait_for_reply(receipt, count)
      options = {}
      if @deadline || @cancelled
        options = { timeout: remaining || DEFAULT_POLL_TIMEOUT_SECS, cancelled: @cancelled }
      end
      result = receipt.wait(**options)
      return result if result.is_a?(Array) && result.size == count

      raise ProtocolError.new('Invalid deployment reply', request_id: receipt.request_id)
    rescue TimeoutError, CancellationCheckFailed => e
      raise UnknownOutcomeError.new('Deployment wait interrupted', request_id: receipt.request_id,
                                    cause_class: e.cause_class || e.class), cause: nil
    end

    def upload(plan, audit)
      listing = submit(:stored_chunks, @store, audit) { @management.stored_chunks(@store) }
      known = wait_for_reply(listing, 1).fetch(0).fetch('value').to_h { |item| [item.fetch('hash').pack('C*'), true] }
      File.open(plan.path, 'rb') do |io|
        chunk = String.new(encoding: Encoding::BINARY)
        plan.hashes.each do |hash|
          remaining
          raise ArgumentError, 'Wasm changed' unless io.read(1 << 20, chunk) && Digest::SHA256.digest(chunk) == hash
          next if known[hash]

          receipt = submit(:upload_chunk, @store, audit) { @management.upload_chunk(@store, chunk) }
          unless wait_for_reply(receipt, 1).dig(0, 'value', 'hash') == hash.bytes
            raise VerificationError.new('Chunk digest mismatch', request_id: receipt.request_id)
          end

          known[hash] = true
        end
        raise ArgumentError, 'Wasm changed' unless io.eof?
      end
    end

    def history
      bounded_read { @management.call('canister_info', { 'canister_id' => @target, 'num_requested_changes' => [1] }) }
    end

    def verify_install(plan, id, before, arg)
      hash = bounded_read { SystemState.canister_module_hash(@agent, @target) }
      raise VerificationError, 'Module hash not yet visible' unless hash
      raise VerificationError, 'Module hash mismatch' unless hash == plan.module_hash.unpack1('H*')

      info = history
      change = info.dig('recent_changes', 0, 'details', 0, 'code_deployment')
      unless info['total_num_changes'] == before + 1 && change && change['module_hash'] == plan.module_hash.bytes &&
             change.fetch('mode').key?(plan.mode.to_s)
        raise VerificationError, 'Deployment history inconclusive'
      end
      args_hash = change.fetch('args_hash').first
      raise VerificationError, 'Argument hash mismatch' if args_hash && args_hash != Digest::SHA256.digest(arg).bytes

      Result.new(id, hash, args_hash ? :matched : :args_hash_unavailable)
    rescue VerificationError => e
      raise e.with_request_id(id), cause: nil
    rescue Error => e
      # The install has already replied. A failed read is not a write rejection.
      raise VerificationError.new('Installation replied but verification failed', request_id: id,
                                  cause_class: e.class), cause: nil
    end
  end
end
