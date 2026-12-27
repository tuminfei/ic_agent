require_relative 'route'
require_relative 'errors'
require 'timeout'
require_relative 'cbor'
require_relative 'certification'

module IcAgent
  class Request
    # Signs a request with an identity's signature and encodes it using CBOR.
    #
    # @param req [Hash] The request to be signed.
    # @param iden [Identity] The identity used for signing.
    # @return [Array] The request ID and the encoded signed request.
    def self.sign_request(req, iden, effective_id: nil)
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
    attr_accessor :identity, :client, :ingress_expiry, :root_key, :nonce_factory

    # Initializes a new IC agent.
    #
    # @param identity [Identity] The identity associated with the agent.
    # @param client [Client] The client used for communication with the IC network.
    # @param nonce_factory [NonceFactory] The factory for generating nonces.
    # @param ingress_expiry [Integer] The expiration time for ingress requests.
    # @param root_key [String] The IC root key used for verification.
    def initialize(identity, client, nonce_factory = nil, ingress_expiry = 300, root_key = IcAgent::IC_ROOT_KEY, verify_query_signatures: true)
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
      decode_cbor(transport { @client.query(canister_id, data) })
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
      transport { @client.read_state(canister_id, data) }
    end

    # Sends a raw query request to a canister and handles the response.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param method_name [String] The name of the method to be called.
    # @param arg [String] The argument to be passed to the method.
    # @param return_type [Object] The expected type of the return value.
    # @param effective_canister_id [String] The effective canister ID (optional).
    # @return [Object] The decoded response from the canister.
    def query_raw(canister_id, method_name, arg, return_type = nil, effective_canister_id = nil)
      req_canister_id = canister_id.is_a?(String) ? Principal.from_str(canister_id).bytes : canister_id.bytes
      Route.validate!(effective_canister_id, req_canister_id, method_name, :query)
      req = {
        'request_type' => 'query',
        'sender' => @identity.sender.bytes,
        'canister_id' => req_canister_id,
        'method_name' => method_name,
        'arg' => [arg].pack('H*'),
        'ingress_expiry' => get_expiry_date
      }

      req_id, data = Request.sign_request(req, @identity)
      query_canister_id = effective_canister_id || canister_id
      result = query_endpoint(query_canister_id, data)
      response = tagged_map(result)
      if @verify_query_signatures
        raise VerificationError, 'Missing query signature' unless response['signatures'].is_a?(Array)

        cert = read_state_raw(query_canister_id, [['subnet']], false)
        Certification.new(@root_key).verify_query!(response, req_id, cert, query_canister_id)
      end
      case response['status']
      when 'replied'
        reply = response['reply']
        raise ProtocolError, 'Missing query reply' unless reply.is_a?(Hash)

        decode_reply(reply['arg'], return_type)
      when 'rejected'
        raise RejectError.new(request_id: req_id, reject_code: response['reject_code'],
                              reject_message: response['reject_message'])
      else
        raise ProtocolError, 'Invalid query status'
      end
    rescue Error => e
      raise unless req_id

      raise e.with_request_id(req_id), cause: nil
    end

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
      req_canister_id = canister_id.is_a?(String) ? Principal.from_str(canister_id).bytes : canister_id.bytes
      Route.validate!(effective_canister_id, req_canister_id, method_name, :call)
      req = {
        'request_type' => 'call',
        'sender' => @identity.sender.bytes,
        'canister_id' => req_canister_id,
        'method_name' => method_name,
        'arg' => [arg].pack('H*'),
        'ingress_expiry' => get_expiry_date
      }
      req_id, data = Request.sign_request(req, @identity)
      eid = effective_canister_id.nil? ? canister_id : effective_canister_id
      polling_options(**kwargs)
      timeout = kwargs.fetch(:timeout, DEFAULT_POLL_TIMEOUT_SECS)
      deadline = monotonic + timeout
      # Preserve the legacy timeout: 0 contract (submit once without polling).
      run = lambda do
        response = submit(eid, req_id, data)
        terminal = synchronous_result(response, eid, req_id)
        status, result, code = terminal || poll(eid, req_id, **kwargs.merge(timeout: [deadline - monotonic, 0].max))
        case status
        when 'rejected'
          raise RejectError.new(request_id: req_id, reject_message: result, reject_code: code, source: :certified)
        when 'replied'
          decode_reply(result, return_type)
        when 'done'
          raise UnknownOutcomeError.new('Update result no longer available', request_id: req_id)
        else
          raise UnknownOutcomeError.new('Update polling deadline reached', request_id: req_id,
                                        cause_class: TimeoutError)
        end
      end
      timeout.zero? ? run.call : within_deadline(deadline, req_id, &run)
    rescue TransportError => e
      raise UnknownOutcomeError.new('Update status unavailable', request_id: req_id,
                                    cause_class: e.cause_class || e.class), cause: nil
    rescue Error => e
      raise unless req_id

      raise e.with_request_id(req_id), cause: nil
    end

    # Sends a raw read state request to a canister and handles the response.
    #
    # @param canister_id [String] The ID of the target canister.
    # @param paths [Array] The paths to read from the canister's state.
    # @param [TrueClass] bls_verify
    # @return [Object] The decoded response from the canister.
    def read_state_raw(canister_id, paths, bls_verify = true)
      req = {
        'request_type' => 'read_state',
        'sender' => @identity.sender.bytes,
        'paths' => paths.map { |path| path.map(&:b) },
        'ingress_expiry' => get_expiry_date
      }
      req_id, data = Request.sign_request(req, @identity, effective_id: canister_id)
      ret = read_state_endpoint(canister_id, data)
      if ['Invalid path requested.', 'Could not parse body as read request: invalid type: byte array, expected a sequence'].include?(ret)
        raise ProtocolError, 'Invalid read_state request'
      end

      encoded = tagged_map(decode_cbor(ret))['certificate']
      raise ProtocolError, 'Missing read_state certificate' unless encoded.is_a?(String)

      cert = Certification.decode(encoded)
      tagged_map(cert)
      verify_certificate(cert, canister_id) if bls_verify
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
      deadline = monotonic + timeout
      status = nil
      while monotonic < deadline
        status, cert = within_deadline(deadline, req_id) { request_status_raw(canister_id, req_id) }
        return terminal_result(status, cert, req_id) if %w[replied rejected done].include?(status)
        unless status.nil? || %w[unknown received processing].include?(status)
          raise ProtocolError.new('Invalid update status', request_id: req_id)
        end

        remaining = deadline - monotonic
        sleep([delay, remaining].min) if remaining.positive?
      end
      [status, nil]
    end

    def submit(effective_id, request_id, envelope)
      if @client.respond_to?(:submit)
        transport { @client.submit(effective_id, request_id, envelope) }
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
      Certification.new(@root_key).verify!(cert, canister_id)
    end

    def extract_der(der)
      Certification.new(@root_key).extract_der(der)
    end

    private

    def within_deadline(deadline, request_id)
      remaining = deadline - monotonic
      raise Timeout::Error unless remaining.positive?

      Timeout.timeout(remaining) { yield }
    rescue Timeout::Error
      raise UnknownOutcomeError.new('Update deadline reached', request_id: request_id,
                                    cause_class: TimeoutError), cause: nil
    end

    def monotonic
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def terminal_result(status, cert, id)
      path = ['request_status', id]
      case status
      when 'replied'
        reply = Certificate.lookup(path + ['reply'], cert)
        raise ProtocolError.new('Missing reply', request_id: id) unless reply.is_a?(String)

        [status, reply]
      when 'rejected'
        message = Certificate.lookup(path + ['reject_message'], cert)
        code = Certificate.lookup(path + ['reject_code'], cert)
        unless message.is_a?(String) && code.is_a?(String) && code.bytesize.between?(1, 10) && code.getbyte(-1) < 128
          raise ProtocolError.new('Invalid rejection evidence', request_id: id)
        end

        [status, message, LEB128.decode_unsigned(StringIO.new(code))]
      when 'done' then [status, nil]
      else raise ProtocolError.new('Missing certified terminal status', request_id: id)
      end
    end

    def synchronous_result(response, effective_id, id)
      return nil if response.nil? || (response.status == 202 && response.body.empty?)
      raise ProtocolError, 'Unexpected synchronous status' unless response.status == 200

      body = tagged_map(decode_cbor(response.body))
      case body['status']
      when 'non_replicated_rejection'
        code = body['reject_code']
        message = body['reject_message']
        unless code.is_a?(Integer) && code.positive? && message.is_a?(String) && message.encoding == Encoding::UTF_8
          raise ProtocolError, 'Invalid non-replicated rejection'
        end

        raise RejectError.new(request_id: id, reject_message: body['reject_message'],
                              reject_code: body['reject_code'], source: :non_replicated)
      when 'replied'
        encoded = body['certificate']
        raise ProtocolError, 'Missing update certificate' unless encoded.is_a?(String)

        cert = Certification.decode(encoded)
        verify_certificate(cert, effective_id)
        status = Certificate.lookup(['request_status', id, 'status'], cert)
        terminal_result(status, cert, id)
      else
        raise ProtocolError, 'Invalid synchronous response'
      end
    rescue CBOR::MalformedFormatError => e
      raise DecodeError.new('Malformed update certificate', cause_class: e.class), cause: nil
    end

    def polling_options(delay: 1, timeout: IcAgent::DEFAULT_POLL_TIMEOUT_SECS)
      unless [delay, timeout].all? { |n| n.is_a?(Numeric) && n.real? && n.finite? } && delay.positive? && timeout >= 0
        raise ArgumentError, 'Invalid polling options'
      end

      [delay, timeout]
    end

    def transport
      yield
    rescue Faraday::TimeoutError, Timeout::Error => e
      raise TimeoutError.new('Transport timed out', cause_class: e.class), cause: nil
    rescue Faraday::Error, IOError, SystemCallError, SocketError => e
      raise TransportError.new('Transport failed', cause_class: e.class), cause: nil
    end

    def decode_cbor(bytes)
      raise ProtocolError, 'Expected CBOR bytes' unless bytes.is_a?(String)

      CBOR.decode(bytes)
    rescue CBOR::MalformedFormatError => e
      raise DecodeError.new('Invalid CBOR response', cause_class: e.class), cause: nil
    end

    def tagged_map(value)
      unless value.is_a?(CBOR::Tagged) && value.value.is_a?(Hash)
        raise ProtocolError, 'Expected a tagged response map'
      end

      value.value
    end

    def decode_reply(bytes, return_type)
      raise ProtocolError, 'Missing reply bytes' unless bytes.is_a?(String)
      return bytes unless bytes.start_with?('DIDL')

      begin
        Candid.decode(bytes.unpack1('H*'), return_type)
      rescue StandardError => e
        raise DecodeError.new('Invalid Candid reply', cause_class: e.class), cause: nil
      end
    end

    def verify_certificate(cert, canister_id)
      valid = begin
        verify(cert, canister_id)
      rescue StandardError => e
        raise VerificationError.new('Certificate verification failed', cause_class: e.class), cause: nil
      end
      raise VerificationError, 'Certificate verification failed' unless valid
    end
  end
end
