# frozen_string_literal: true

require 'securerandom'
require 'json'

module IcAgent
  class SignedUpdate < SignedEnvelope
    attr_reader :method_name, :argument_hash

    private

    def kind
      'call'
    end
  end

  # A nil reply requires a status check with the original ID.
  class SignedSubmission
    attr_reader :request_id, :reply

    def initialize(id, reply)
      @request_id = id
      @reply = reply&.freeze
      freeze
    end

    def inspect
      '#<IcAgent::SignedSubmission>'
    end
  end

  class Agent
    def sign_update(canister_id, method_name, bytes)
      operation_copy.build_signed_update(canister_id, method_name, bytes)
    end

    def inspect_signed_update(bytes, **expected)
      SignedUpdate.new(bytes, **expected, root_key: @root_key, delegation_age: delegation_age)
    end

    def submit_signed_update(bytes, checkpoint:, timeout: configured_timeout(:update) || 30, **expected)
      polling_options(timeout: timeout)
      writer = operation_copy
      request = SignedUpdate.new(bytes, **expected, root_key: writer.root_key, delegation_age: delegation_age)
      writer.dispatch_signed_update(request, checkpoint, timeout)
    end

    # Read only trusted application-owned files, never a relay-provided path.
    def signed_status_options(checkpoint)
      data = File.binread(File.expand_path(checkpoint), 4097)
      raise ArgumentError unless data && data.bytesize <= 4096

      row = JSON.parse(data)
      raise ArgumentError unless row.fetch('version') == 1 && row.fetch('root') == Digest::SHA256.hexdigest(@root_key)
      raise ArgumentError unless /\A[0-9a-f]{64}\z/.match?(row.fetch('request_id'))

      raise ArgumentError unless Principal.from_str(row.fetch('canister_id')).bytes.bytesize.between?(1, 29)

      sender = Principal.from_str(row.fetch('sender')).bytes
      raise ArgumentError unless sender.bytesize == 29 && sender.getbyte(-1) == PrincipalSort::SELF_AUTHENTICATING

      { root_hash: row.fetch('root').freeze, canister_id: row.fetch('canister_id').freeze, sender: row.fetch('sender').freeze,
        request_id: [row.fetch('request_id')].pack('H*').freeze }.freeze
    rescue StandardError
      raise VerificationError, 'Invalid signed update record or trust root', cause: nil
    end

    protected

    def build_signed_update(route, name, bytes)
      raise ArgumentError, 'Expected binary arguments' unless bytes.is_a?(String) && bytes.encoding == Encoding::BINARY
      target = Principal.from_str(route)
      raise ArgumentError, 'Expected ordinary canister and authenticated sender' if target.bytes.empty? || get_principal.bytes == Principal.anonymous.bytes

      content = { 'request_type' => 'call', 'canister_id' => target.bytes, 'method_name' => name,
                  'arg' => bytes.b, 'sender' => get_principal.bytes, 'ingress_expiry' => offline_expiry,
                  'nonce' => @nonce_factory ? update_nonce : SecureRandom.random_bytes(16) }
      id, wire = Request.sign_request(content, signing_identity, root_key: @root_key)
      SignedUpdate.new(wire, root_key: @root_key, delegation_age: delegation_age, canister_id: route, method_name: name, sender: get_principal.to_str,
                             argument_hash: Digest::SHA256.digest(bytes), request_id: id)
    end

    def dispatch_signed_update(request, checkpoint, timeout)
      deadline = monotonic + timeout
      id = request.request_id
      guard = -> { signed_budget(request, deadline, id) }
      guard.call
      reserve_submission(request, checkpoint)
      reserved = true
      @binary_call = true
      within_deadline(monotonic + guard.call, id) do
        response = begin
          submit(request.canister_id, id, request.to_bytes) { guard.call }
        rescue StandardError => e
          raise UnknownOutcomeError.new('Signed submission outcome unknown', request_id: id, cause_class: e.class, **relay_diagnostics(e)), cause: nil
        end
        terminal = synchronous_result(response, request.canister_id, id)
        SignedSubmission.new(id, terminal && update_result(terminal, id, nil))
      end
    rescue Error => e
      # A reservation conflict belongs to an earlier operation, possibly with a different ID.
      raise unless reserved

      raise e.with_request_id(id), cause: nil
    rescue StandardError => e
      raise UnknownOutcomeError.new('Signed submission outcome unknown', request_id: id, cause_class: e.class, **relay_diagnostics(e)), cause: nil
    end

    private

    def reserve_submission(request, checkpoint)
      path = File.expand_path(checkpoint)
      record = { version: 1, canister_id: request.canister_id, sender: request.sender,
                 request_id: request.request_id.unpack1('H*'), root: Digest::SHA256.hexdigest(@root_key) }
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        file.write(JSON.generate(record))
        file.fsync
      end
      File.open(File.dirname(path), File::RDONLY, &:fsync)
    rescue Errno::EEXIST
      raise AgentError, 'Checkpoint already reserved. Reconcile the original request.', cause: nil
    rescue SystemCallError, IOError, ArgumentError, ::TypeError
      raise AgentError, 'Cannot persist signed update checkpoint', cause: nil
    end
  end
end
