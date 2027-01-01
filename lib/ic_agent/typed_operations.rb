# frozen_string_literal: true

require 'openssl'
require_relative 'file_recovery'
require 'json'

module IcAgent
  # Only the ID and MAC are exported. Recovery requires the original actor context.
  module RecoveryRecord
    module_function

    def context(agent, target, route, method, did)
      JSON.generate(['ic_agent/receipt/v1', agent.get_principal.to_str,
                     Digest::SHA256.hexdigest(agent.root_key), target, route, method, did]).freeze
    end

    def dump(context, id, key)
      raise ArgumentError, 'Expected a dedicated 32-byte recovery key' unless key.is_a?(String) && key.bytesize == 32
      raise ArgumentError, 'Missing submission context' unless context

      token = "v1.#{id.unpack1('H*')}"
      token + '.' + OpenSSL::HMAC.hexdigest('SHA256', key, context + token)
    end

    def load(context, token, key)
      unless token.is_a?(String) && token.bytesize == 132 && token.b.match?(/\Av1\.[0-9a-f]{64}\.[0-9a-f]{64}\z/)
        raise VerificationError, 'Invalid recovery record'
      end

      id = [token.b.byteslice(3, 64)].pack('H*')
      unless OpenSSL.fixed_length_secure_compare(dump(context, id, key), token.b)
        raise VerificationError, 'Invalid recovery record'
      end

      id
    end
  end
  private_constant :RecoveryRecord

  class UnknownOutcomeError
    def with_request_id(id)
      copy = super
      copy.instance_variable_set(:@recovery_context, nil) unless copy.request_id == request_id
      copy
    end

    # Available only on an uncertain typed submission with a request ID.
    def recovery_record(key:)
      RecoveryRecord.dump(@recovery_context, request_id, key)
    end

    private

    def with_recovery_context(context)
      return self if @recovery_context

      copy = dup
      copy.instance_variable_set(:@recovery_context, context)
      copy
    end
  end

  # A submitted operation. Only status reads can be scheduled.
  class TypedReceipt
    attr_reader :request_id, :effective_id

    def initialize(receipt, context = nil)
      @context = context
      @receipt = receipt
      @request_id = receipt.request_id
      @effective_id = receipt.effective_id
    end

    def inspect
      '#<IcAgent::TypedReceipt>'
    end

    def recovery_record(key:)
      RecoveryRecord.dump(@context, request_id, key)
    end

    def wait(**options)
      result = @receipt.wait(**options)
      raise DecodeError.new('Expected Candid update reply', request_id: request_id) unless result.is_a?(Array)

      result.map { |item| item.fetch('value') }
    end

    def wait_async(pool:, timeout: DEFAULT_POLL_TIMEOUT_SECS, delay: 1, cancelled: nil)
      raise ArgumentError, 'Expected QueryPool' unless pool.is_a?(QueryPool)
      options = CallOptions.new(timeout: timeout, cancelled: cancelled)
      # A zero-time wait inspects only cached terminal state. Queueing it
      # would expire the handle before even checking that state.
      if options.timeout.zero?
        begin
          return Wait.new(nil, request_id, result: wait(timeout: 0, delay: delay, cancelled: cancelled))
        rescue Error => e
          return Wait.new(nil, request_id, error: e)
        end
      end

      handle = pool.send(:schedule, options) do |remaining, stop|
        wait(timeout: remaining, delay: delay, cancelled: stop)
      end
      Wait.new(handle, request_id)
    rescue Error => e
      raise e.with_request_id(request_id), cause: nil
    end

    class Wait
      def initialize(handle, id, result: nil, error: nil)
        @result = result
        @error = error
        @handle = handle
        @id = id
      end

      def inspect
        '#<IcAgent::TypedReceipt::Wait>'
      end

      def cancel
        @handle ? @handle.cancel : false
      end

      def value(timeout: nil)
        raise @error if @error
        return @result unless @handle

        @handle.value(timeout: timeout)
      rescue TimeoutError
        raise UnknownOutcomeError.new('Local wait stopped', request_id: @id), cause: nil
      rescue Error => e
        raise e.with_request_id(@id), cause: nil
      end
    end
  end

  class Canister
    def submit_update(name, *values, options: @options, recovery_store: nil)
      raise ArgumentError unless recovery_store.nil? || recovery_store.respond_to?(:persist)
      if @service.key?('submit_update')
        raise ArgumentError, 'DID defines submit_update; use invoke for that remote method'
      end
      raise ArgumentError, 'Expected built-in Agent' unless @agent.instance_of?(Agent)
      opts = TypedCall.validate(options) || @agent.send(:default_call_options, :update)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + opts.timeout
      target = @canister_id.dup.freeze

      sender = @agent.send(:operation_copy)
      raise ArgumentError, 'Expected built-in submission' unless sender.method(:submit_update).owner == Agent
      method = name.to_s.dup.freeze
      TypedCall.check_update(sender, target, @service.fetch(method))
      args, returns, _, route = TypedCall.arguments(@service, target, method, values)
      context = RecoveryRecord.context(sender, target, route, method, @did_sha256)
      bytes = Candid.encode_bytes(args)
      remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      raise TimeoutError, 'Expired before submission' unless remaining.positive?

      receipt = sender.send(:run_submission, target, method, bytes, returns, route,
                            remaining, true, opts.cancelled, context, recovery_store)
      TypedReceipt.new(receipt, context)
    end

    def resume_update(name, request_id:)
      signature = @service.fetch(name.to_s)
      TypedCall.check_update(@agent, @canister_id, signature)
      TypedReceipt.new(@agent.resume_update(@canister_id, request_id, signature[1]))
    end

    def restore_update(name, record:, key:)
      method = name.to_s.dup.freeze
      signature = @service.fetch(method)
      target = @canister_id.dup.freeze
      TypedCall.check_update(@agent, target, signature)
      reader = @agent.send(:operation_copy)
      context = RecoveryRecord.context(reader, target, target, method, @did_sha256)
      id = RecoveryRecord.load(context, record, key)
      TypedReceipt.new(reader.resume_update(target, id, signature[1]), context)
    end

    def query_many(requests, pool:, options: @options)
      raise ArgumentError, 'Expected request list and QueryPool' unless requests.is_a?(Array) && pool.is_a?(QueryPool)
      raise ArgumentError, 'Expected built-in Agent' unless @agent.instance_of?(Agent) && @agent.method(:query_raw).owner == Agent

      opts = TypedCall.validate(options) || @agent.send(:default_call_options, :query)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + opts.timeout
      reader = @agent.send(:operation_copy)
      target = reader.send(:snapshot_target, @canister_id)
      calls = requests.map do |request|
        raise ArgumentError, 'Expected [method, *args]' unless request.is_a?(Array) && !request.empty?

        method = request.first.to_s.dup.freeze
        args, returns, mode, route = TypedCall.arguments(@service, target, method, request.drop(1))
        raise ArgumentError, 'Expected a read-only method' unless %w[query composite_query].include?(mode)

        [method, reader.send(:snapshot_target, route), TypedCall.encode(args).freeze, returns]
      end
      jobs = calls.map do |method, route, bytes, returns|
        reader.send(:enqueue_candid, pool, opts, deadline, target, method, route, bytes, returns)
      rescue Error => e
        e
      end
      jobs.each_with_index.map do |job, i|
        raise job if job.is_a?(Error)

        value = job.value
        raise DecodeError, 'Expected Candid query reply' unless value.is_a?(Array)

        QueryBatch::Result.new(i, value, nil)
      rescue Error, ArgumentError => e
        QueryBatch::Result.new(i, nil, e)
      end
    end
  end
end
