# frozen_string_literal: true

module IcAgent
  # The IC signs the status path. Its effective route must come from the original call.
  class SignedStatus < SignedEnvelope
    attr_reader :update_id

    private

    def kind
      'read_state'
    end

    def validate_content(content, _target, method_name, argument_hash, id)
      keys!(content, %w[request_type sender paths ingress_expiry])
      raise ArgumentError unless method_name.nil? && argument_hash.nil?
      raise ArgumentError unless text?(content['request_type']) && content['request_type'] == kind
      raise ArgumentError unless binary?(id) && id.bytesize == 32
      raise ArgumentError unless content['paths'] == [['request_status'.b, id]] && content['paths'].first.all? { |s| binary?(s) }

      @update_id = id.b.freeze
    end
  end

  class Agent
    def sign_request_status(canister_id, request_id)
      operation_copy.build_status(canister_id, request_id)
    end

    def request_status_signed(bytes, canister_id:, sender:, request_id:, root_hash: nil, timeout: configured_timeout(:query) || 30)
      reader = operation_copy
      reader.check_signed_root(root_hash)
      status = SignedStatus.new(bytes, root_key: reader.root_key, delegation_age: delegation_age, canister_id: canister_id, sender: sender, request_id: request_id)
      reader.read_signed_status(status, timeout)
    end

    def wait_signed(bytes, canister_id:, sender:, request_id:, root_hash: nil, timeout: configured_timeout(:query) || 30, delay: 1, cancelled: nil)
      reader = operation_copy
      reader.check_signed_root(root_hash)
      status = SignedStatus.new(bytes, root_key: reader.root_key, delegation_age: delegation_age, canister_id: canister_id, sender: sender, request_id: request_id)
      reader.await_signed_status(status, timeout, delay, cancelled)
    end

    protected

    def check_signed_root(expected)
      raise VerificationError, 'Recovery root changed' unless expected.nil? || expected == Digest::SHA256.hexdigest(@root_key)
    end

    def offline_expiry
      return get_expiry_date unless @identity.is_a?(DelegateIdentity)

      [get_expiry_date, *@identity.delegations.map { |link| link.fetch('delegation').fetch('expiration') }].min
    end

    def build_status(route, id)
      raise ArgumentError, 'Expected binary update ID' unless id.is_a?(String) && id.encoding == Encoding::BINARY && id.bytesize == 32

      content = { 'request_type' => 'read_state', 'sender' => get_principal.bytes,
                  'paths' => [['request_status'.b, id.b]], 'ingress_expiry' => offline_expiry }
      _, wire = Request.sign_request(content, signing_identity, effective_id: route, root_key: @root_key)
      SignedStatus.new(wire, root_key: @root_key, delegation_age: delegation_age, canister_id: route, sender: get_principal.to_str, request_id: id)
    end

    def signed_budget(request, deadline, id)
      seconds = (request.ingress_expiry - Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)) / 1e9
      remaining = [deadline - monotonic, seconds].min
      raise UnknownOutcomeError.new('Signed request expired or deadline reached', request_id: id) unless remaining.positive?

      remaining
    end

    def read_signed_status(request, timeout)
      polling_options(timeout: timeout)
      id = request.update_id
      deadline = monotonic + timeout
      within_deadline(monotonic + signed_budget(request, deadline, id), id) do
        fetch_signed_status(request, deadline)
      end
    end

    def fetch_signed_status(request, deadline, cancelled = nil)
      id = request.update_id
      @query_budget = lambda do
        signed_cancelled!(cancelled, id)
        signed_budget(request, deadline, id)
      end
      response = begin
        read_state_endpoint(request.canister_id, request.to_bytes)
      rescue UnknownOutcomeError
        raise UnknownOutcomeError.new('Signed status wait interrupted', request_id: id), cause: nil
      rescue StandardError => e
        raise TransportError.new('Signed status read failed', request_id: id, cause_class: e.class, **relay_diagnostics(e)), cause: nil
      end
      encoded = tagged_map(decode_cbor(response)).fetch('certificate', nil)
      raise ProtocolError, 'Missing state certificate' unless encoded.is_a?(String)
      cert = Certification.decode(encoded)
      tagged_map(cert)
      verify_certificate(cert, request.canister_id)
      proof, value = Certificate.lookup_result(['request_status', id, 'status'], cert)
      raise VerificationError, 'Incomplete status proof' if proof == :unknown
      raise ProtocolError, 'Invalid status' if proof == :found && !%w[unknown received processing replied rejected done].include?(value)
      @query_budget.call
      [value, cert]
    rescue CBOR::MalformedFormatError
      raise DecodeError.new('Invalid status certificate', request_id: id), cause: nil
    rescue Error => e
      raise e.with_request_id(id), cause: nil
    end

    def await_signed_status(request, timeout, delay, cancelled)
      polling_options(timeout: timeout, delay: delay)
      id = request.update_id
      @binary_call = true
      deadline = monotonic + timeout
      within_deadline(monotonic + signed_budget(request, deadline, id), id) do
        poll_signed_status(request, deadline, delay, cancelled)
      end
    end

    private

    def signed_cancelled!(callback, id)
      stopped = begin
        callback&.call
      rescue StandardError => e
        raise UnknownOutcomeError.new('Status cancellation check failed', request_id: id, cause_class: e.class), cause: nil
      end
      raise UnknownOutcomeError.new('Status wait cancelled', request_id: id) if stopped
    end

    def poll_signed_status(request, deadline, delay, cancelled)
      id = request.update_id
      loop do
        signed_cancelled!(cancelled, id)
        status, cert = fetch_signed_status(request, deadline, cancelled)
        signed_cancelled!(cancelled, id)
        return update_result(terminal_result(status, cert, id), id, nil) if %w[replied rejected done].include?(status)

        wake = monotonic + delay
        while (pause = wake - monotonic).positive?
          signed_cancelled!(cancelled, id)
          sleep([pause, signed_budget(request, deadline, id), 0.05].min)
        end
      end
    end
  end
end
