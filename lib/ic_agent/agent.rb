require_relative 'instrumentation'
require_relative 'route'
require_relative 'update_receipt'
require_relative 'query_batch'
require_relative 'errors'
require 'timeout'
require_relative 'protocol/requests'
require_relative 'protocol/updates'
require_relative 'protocol/responses'
require_relative 'cbor'
require_relative 'certification'

module IcAgent
  class Request
    # Signs a request with an identity's signature and encodes it using CBOR.
    #
    # @param req [Hash] The request to be signed.
    # @param iden [Identity] The identity used for signing.
    # @return [Array] The request ID and the encoded signed request.
    def self.sign_request(req, iden, effective_id: nil, root_key: IcAgent::IC_ROOT_KEY)
      if req['request_type'] == 'read_state' && req.key?('sender_info')
        raise ArgumentError, 'read_state does not accept sender_info'
      end
      if iden.is_a?(CertifiedIdentity)
        if req['request_type'] == 'read_state'
          iden.check_root!(root_key)
        else
          req = req.merge('sender_info' => iden.sender_info(root_key))
        end
      end
      req_id = IcAgent::Utils.to_request_id(req)
      msg = IcAgent::IC_REQUEST_DOMAIN_SEPARATOR + req_id
      envelop = { 'content' => req }
      if iden.is_a?(DelegateIdentity)
        target = req['canister_id']
        target ||= effective_id.is_a?(String) ? Principal.from_str(effective_id).bytes : effective_id&.bytes
        _, signature = iden.sign(msg, target: target, request_type: req['request_type'])
        key = iden.der_pubkey
        envelop['sender_delegation'] = iden.delegations
      else
        key, signature = iden.sign(msg)
      end
      if req['sender'] != Principal.anonymous.bytes
        raise VerificationError, 'Missing sender signature' unless key && signature

        envelop['sender_pubkey'] = key.b
        envelop['sender_sig'] = signature.b
      end
      [req_id, CBOR.encode(envelop)]
    end
  end

  class Agent
    include Protocol::Requests
    include Protocol::Responses
    include Protocol::Updates

    attr_accessor :identity, :client, :ingress_expiry, :nonce_factory
    attr_reader :root_key

    def root_key=(key)
      @root_key = key.b.freeze
    end

    # Initializes a new IC agent.
    #
    # @param identity [Identity] The identity associated with the agent.
    # @param client [Client] The client used for communication with the IC network.
    # @param nonce_factory [NonceFactory] The factory for generating nonces.
    # @param ingress_expiry [Integer] The expiration time for ingress requests.
    # @param root_key [String] The IC root key used for verification.
    def initialize(identity, client, nonce_factory = nil, ingress_expiry = 300, root_key = IcAgent::IC_ROOT_KEY, verify_query_signatures: true, observer: nil, native_bls: nil, config: nil)
      raise ArgumentError, 'Invalid native verifier' unless native_bls.nil? || native_bls.instance_of?(NativeBLS)

      @native_bls = native_bls
      raise ArgumentError unless config.nil? || config.instance_of?(AgentConfig)
      raise ArgumentError if config && verify_query_signatures != true

      @config = config
      @observer = observer || config&.observer
      @identity = identity
      @client = client
      @ingress_expiry = ingress_expiry
      @root_key = root_key.b.freeze
      unless [true, false].include?(verify_query_signatures)
        raise ArgumentError, 'Expected boolean verification setting'
      end
      @verify_query_signatures = verify_query_signatures
      @nonce_factory = nonce_factory
    end

    # Retrieves the principal associated with the agent's identity.
    #
    # @return [Principal] The principal associated with the agent.
    def get_principal
      @identity.sender
    end

    attr_reader :observer
    protected :observer

    def verify_query_signatures?
      @verify_query_signatures
    end

    # Calculates the expiration date for ingress requests.
    #
    # @return [Integer] The expiration date in nanoseconds.
    def get_expiry_date
      ((Time.now.to_i + @ingress_expiry) * 10**9).to_i
    end

    # Sends a query request to a canister and decodes the response using CBOR.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param data [Hash] The data to be sent in the query request.
    # @return [Object] The decoded response from the canister.
    def query_endpoint(canister_id, data)
      decode_cbor(client_read(:query, canister_id, data))
    end

    # Calls a method on a canister and returns the request ID.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param request_id [String] The ID of the request.
    # @param data [Hash] The data to be sent in the call request.
    # @return [String] The request ID.
    def call_endpoint(canister_id, request_id, data)
      transport { @client.call(canister_id, request_id, data) }
      request_id
    rescue TransportError => e
      raise UnknownOutcomeError.new('Update submission outcome unknown', request_id: request_id,
                                    cause_class: e.cause_class || e.class), cause: nil
    end

    # Reads the state of a canister.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param data [Hash] The data to be sent in the read state request.
    # @return [Object] The response from the canister.
    def read_state_endpoint(canister_id, data)
      client_read(:read_state, canister_id, data)
    end

    # Sends a raw query request to a canister and handles the response.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param method_name [String] The name of the method to be called.
    # @param arg [String] The argument to be passed to the method.
    # @param return_type [Object] The expected type of the return value.
    # @param effective_canister_id [String] The effective canister ID (optional).
    # @return [Object] The decoded response from the canister.
    def query_raw(canister_id, method_name, arg, return_type = nil, effective_canister_id = nil, timeout: nil, cancelled: nil)
      operation_copy.bounded_query(canister_id, method_name, arg, return_type, effective_canister_id, timeout, cancelled)
    end

    # Binary Candid input with the same typed reply as query_raw/update_raw.
    def invoke_candid(operation, id, name, bytes, returns, route, timeout: nil, cancelled: nil)
      raise ArgumentError, 'Expected binary String' unless bytes.is_a?(String) && bytes.encoding == Encoding::BINARY

      raise ArgumentError, 'Expected cancellation callback' unless cancelled.nil? || cancelled.respond_to?(:call)
      if !timeout.nil? && !(timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout.positive?)
        raise ArgumentError, 'Invalid Candid timeout'
      end

      operation_copy.run_candid(operation, id, name, bytes, returns, route, timeout, cancelled)
    end

    def run_candid(operation, id, name, bytes, returns, route, timeout, cancelled)
      @binary_input = true
      case operation
      when :query_raw then bounded_query(id, name, bytes, returns, route, timeout, cancelled)
      when :update_raw
        return run_update(id, name, bytes, returns, route) unless timeout || cancelled

        timeout ||= configured_timeout(:update) || DEFAULT_POLL_TIMEOUT_SECS
        deadline = monotonic + timeout
        receipt = run_submission(id, name, bytes, returns, route, timeout, true, cancelled)
        remaining = deadline - monotonic
        unless remaining.positive?
          raise UnknownOutcomeError.new('Deadline after submission', request_id: receipt.request_id)
        end

        guard = lambda do
          cancelled.call
        rescue StandardError => e
          raise UnknownOutcomeError.new('Cancellation check failed after submission',
                                        request_id: receipt.request_id, cause_class: e.class), cause: nil
        end if cancelled
        # This operation owns its Agent copy. Status reads may queue behind
        # another request after the write has already been accepted.
        @query_budget = -> { check_cancelled(guard, receipt.request_id) } if guard
        receipt.wait(timeout: remaining, cancelled: guard)
      else raise ArgumentError, 'Unsupported Candid operation'
      end
    end

    protected :run_candid

    def query_bytes(canister_id, method_name, bytes, effective_canister_id = nil, timeout: nil, cancelled: nil)
      operation_copy.run_bytes(:query, canister_id, method_name, bytes, effective_canister_id, timeout: timeout, cancelled: cancelled)
    end

    def update_bytes(canister_id, method_name, bytes, effective_canister_id = nil, **options)
      operation_copy.run_bytes(:call, canister_id, method_name, bytes, effective_canister_id, **options)
    end

    def bounded_query(target, method, arg, returns, route, timeout, cancelled)
      unless timeout.nil? || (timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout >= 0)
        raise ArgumentError, 'Invalid query timeout'
      end

      timeout = @config.query_timeout if timeout.nil? && @config
      deadline = monotonic + timeout if timeout
      if deadline || cancelled
        @query_budget = lambda do
          raise TimeoutError, 'Query cancelled' if cancelled&.call
          next unless deadline

          remaining = deadline - monotonic
          raise TimeoutError, 'Query deadline reached' unless remaining.positive?

          remaining
        end
      end
      Timeout.timeout(@query_budget&.call) { run_query(target, method, arg, returns, route) }
    rescue Timeout::Error
      raise TimeoutError.new('Query deadline reached', request_id: @query_id), cause: nil
    end
    protected :bounded_query

    def run_query(canister_id, method_name, arg, return_type, effective_canister_id)
      canister_id = snapshot_target(canister_id)
      effective_canister_id = snapshot_target(effective_canister_id) if effective_canister_id
      req_id, data = signed_call(:query, canister_id, method_name, arg, effective_canister_id)
      verified_query_reply(effective_canister_id || canister_id, req_id, data, return_type)
    rescue Error => e
      raise unless req_id

      raise e.with_request_id(req_id), cause: nil
    end

    def verified_query_reply(query_canister_id, req_id, data, return_type)
      @query_id = req_id
      result = query_endpoint(query_canister_id, data)
      response = tagged_map(result)
      if @verify_query_signatures
        raise VerificationError, 'Missing query signature' unless response['signatures'].is_a?(Array)

        start = monotonic if @observer
        begin
          cert = read_state_raw(query_canister_id, [['subnet']], false)
        ensure
          Instrumentation.emit(@observer, :auth_read, start, !cert.nil?) if start
        end
        if @observer
          Instrumentation.measure(@observer, :verify_query) do
            certification.verify_query!(response, req_id, cert, query_canister_id)
          end
        else
          certification.verify_query!(response, req_id, cert, query_canister_id)
        end
      end
      @query_budget&.call
      value = if @observer
        Instrumentation.measure(@observer, :decode) { query_result(response, req_id, return_type) }
      else
        query_result(response, req_id, return_type)
      end
      @query_budget&.call
      value
    end
    private :verified_query_reply

    protected :run_query

    # Sends a raw update request to a canister and handles the response.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param method_name [String] The name of the method to be called.
    # @param arg [String] The argument to be passed to the method.
    # @param return_type [Object] The expected type of the return value.
    # @param effective_canister_id [String] The effective canister ID (optional).
    # @param kwargs [Hash] Additional keyword arguments.
    # @return [Object] The decoded response from the canister.
    def update_raw(canister_id, method_name, arg, return_type = nil, effective_canister_id = nil, **kwargs)
      operation_copy.run_update(canister_id, method_name, arg, return_type, effective_canister_id, **kwargs)
    end

    # Blocks until the first response. Never retries a write or starts a polling thread.
    def submit_update(canister_id, method_name, arg, return_type = nil, effective_canister_id = nil,
                      timeout: @config&.update_timeout || DEFAULT_POLL_TIMEOUT_SECS, binary: false, cancelled: nil)
      raise ArgumentError, 'Expected boolean binary mode' unless [true, false].include?(binary)
      raise ArgumentError, 'Expected cancellation callback' unless cancelled.nil? || cancelled.respond_to?(:call)

      if binary && !(arg.is_a?(String) && arg.encoding == Encoding::BINARY)
        raise ArgumentError, 'Expected binary String'
      end

      operation_copy.run_submission(canister_id, method_name, arg, return_type, effective_canister_id,
                                    timeout, binary, cancelled)
    end

    def resume_update(effective_id, request_id, return_type = nil, bytes: false)
      raise ArgumentError, 'Unexpected return type for bytes' if bytes && !return_type.nil?

      unless request_id.is_a?(String) && request_id.bytesize == 32 && request_id.encoding == Encoding::BINARY
        raise ArgumentError, 'Expected a 32-byte binary request ID'
      end

      Route.endpoint(effective_id, :read_state)
      operation_copy.build_receipt(effective_id, request_id, return_type, nil, bytes: bytes)
    end

    def query_many(requests, concurrency: 4, timeout: @config&.query_timeout || DEFAULT_POLL_TIMEOUT_SECS, cancelled: nil)
      QueryBatch.new(operation_copy, requests, concurrency, timeout, cancelled, @observer).run
    end

    # Sends a raw read state request to a canister and handles the response.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param paths [Array] The paths to read from the canister's state.
    # @param bls_verify [Boolean] verify the state certificate before returning it
    # @param max_bytes [Integer, nil] maximum encoded HTTP body size
    # @param max_items [Integer, nil] item cap for each of the envelope and certificate
    # @param root_only [Boolean] reject delegations and require verification
    # @return [Object] The decoded response from the canister.
    def read_state_raw(canister_id, paths, bls_verify = true, max_bytes: nil, max_items: nil, root_only: false)
      unless [max_bytes, max_items].compact.all? { |n| n.is_a?(Integer) && n >= 0 }
        raise ArgumentError, 'Expected nonnegative state budgets'
      end
      req_id, data = signed_state(canister_id, paths)
      ret = read_state_endpoint(canister_id, data)
      raise ProtocolError, 'Expected CBOR bytes' unless ret.is_a?(String)
      raise VerificationError, 'State response exceeds budget' if max_bytes && ret.bytesize > max_bytes

      if ['Invalid path requested.', 'Could not parse body as read request: invalid type: byte array, expected a sequence'].include?(ret)
        raise ProtocolError, 'Invalid read_state request'
      end

      limits = max_items ? { max_items: max_items } : {}
      encoded = tagged_map(decode_cbor(ret, **limits))['certificate']
      raise ProtocolError, 'Missing read_state certificate' unless encoded.is_a?(String)

      cert = Certification.decode(encoded, **limits)
      tagged_map(cert)
      raise VerificationError, 'Delegated directory' if root_only && Certificate.delegation(cert)

      verify_certificate(cert, canister_id) if bls_verify || root_only
      cert
    rescue CBOR::MalformedFormatError => e
      raise DecodeError.new('Malformed state certificate', request_id: req_id, cause_class: e.class), cause: nil
    rescue Error => e
      raise unless req_id

      raise e.with_request_id(req_id), cause: nil
    end

    # Retrieves the status and certificate of a request from a canister.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param req_id [String] The ID of the request.
    # @return [Array] The status and certificate of the request.
    def request_status_raw(canister_id, req_id)
      paths = [['request_status', req_id]]
      cert = read_state_raw(canister_id, paths)
      status = IcAgent::Certificate.lookup(['request_status', req_id, 'status'], cert)
      [status, cert]
    rescue Error => e
      raise e.with_request_id(req_id), cause: nil
    end

    # Polls a canister for the status of a request.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param req_id [String] The ID of the request.
    # @param delay [Integer] The delay between each poll attempt (in seconds).
    # @param timeout [Integer] The maximum timeout for polling.
    def poll(canister_id, req_id, delay = 1, timeout = IcAgent::DEFAULT_POLL_TIMEOUT_SECS, **options)
      delay, timeout = polling_options(**{ delay: delay, timeout: timeout }.merge(options))
      poll_until(canister_id, req_id, delay, timeout)
    end

    def submit(effective_id, request_id, envelope, &before_send)
      if @client.respond_to?(:submit)
        before_send = nil unless @client.is_a?(Client) && @client.method(:submit).owner == Client
        transport { @client.submit(effective_id, request_id, envelope, &before_send) }
      else
        call_endpoint(effective_id, request_id, envelope)
        nil
      end
    rescue TransportError => e
      raise UnknownOutcomeError.new('Submission outcome unknown', request_id: request_id,
                                    cause_class: e.cause_class || e.class), cause: nil
    end

    def wait(effective_id, request_id, **options)
      poll(effective_id, request_id, **options)
    end

    def verify(cert, canister_id)
      certification.verify!(cert, canister_id)
    end

    def extract_der(der)
      Certification.new(@root_key).extract_der(der)
    end

    private

    def certification
      return Certification.new(@root_key) unless @native_bls || @config

      Certification.new(@root_key, native_bls: @native_bls, delegation_age: delegation_age)
    end

    def signing_identity
      identity = @identity
      return identity unless @config && identity.is_a?(CertifiedIdentity)

      identity.send(:with_delegation_age, delegation_age)
    end

    def configured_timeout(operation)
      return unless @config

      operation == :query ? @config.query_timeout : @config.update_timeout
    end

    def default_call_options(operation)
      CallOptions.new(timeout: configured_timeout(operation) || DEFAULT_POLL_TIMEOUT_SECS)
    end

    def delegation_age
      @config ? @config.delegation_age : 14 * 86_400
    end

    # Per-call state must stay writable even when the shared Agent is frozen.
    def operation_copy
      clone(freeze: false)
    end

    def run_bytes(kind, target, method, bytes, route, **options)
      unless bytes.is_a?(String) && bytes.encoding == Encoding::BINARY
        raise ArgumentError, 'Expected binary String'
      end

      @binary_call = true
      return run_update(target, method, bytes, nil, route, **options) if kind == :call

      bounded_query(target, method, bytes, nil, route, options[:timeout], options[:cancelled])
    end
    protected :run_bytes

    def relay_diagnostics(error)
      return {} unless error.is_a?(Error)

      status = error.http_status
      return {} unless status.is_a?(Integer) && status.between?(100, 599) && %i[read submit].include?(error.phase)

      { http_status: status, phase: error.phase }
    end

    def client_read(kind, target, data)
      @query_budget&.call
      options = @query_budget && @client.is_a?(Client) && @client.method(kind).owner == Client ? { budget: @query_budget } : {}
      result = begin
        transport { @client.public_send(kind, target, data, **options) }
      rescue StandardError => e
        raise unless @signed_relay

        error = e.is_a?(TimeoutError) ? TimeoutError : TransportError
        raise error.new('Signed query transport failed', cause_class: e.class, **relay_diagnostics(e)), cause: nil
      end
      @query_budget&.call
      result
    end

    def transport
      yield
    rescue Faraday::TimeoutError, Timeout::Error => e
      raise TimeoutError.new('Transport timed out', cause_class: e.class), cause: nil
    rescue Faraday::Error, IOError, SystemCallError, SocketError => e
      raise TransportError.new('Transport failed', cause_class: e.class), cause: nil
    end

    def verify_certificate(cert, canister_id)
      valid = begin
        if @observer
          Instrumentation.measure(@observer, :verify_state) { verify(cert, canister_id) }
        else
          verify(cert, canister_id)
        end
      rescue StandardError => e
        raise VerificationError.new('Certificate verification failed', cause_class: e.class), cause: nil
      end
      raise VerificationError, 'Certificate verification failed' unless valid
    end
  end
end
