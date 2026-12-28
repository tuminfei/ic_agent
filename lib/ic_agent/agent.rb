require_relative 'errors'
require 'timeout'
require_relative 'cbor'
require 'bls'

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
    def initialize(identity, client, nonce_factory = nil, ingress_expiry = 300, root_key = IcAgent::IC_ROOT_KEY)
      @identity = identity
      @client = client
      @ingress_expiry = ingress_expiry
      @root_key = root_key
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
      req = {
        'request_type' => 'query',
        'sender' => @identity.sender.bytes,
        'canister_id' => req_canister_id,
        'method_name' => method_name,
        'arg' => [arg].pack('H*'),
        'ingress_expiry' => get_expiry_date
      }

      req_id, data = Request.sign_request(req, @identity)
      result = query_endpoint(effective_canister_id || canister_id, data)
      response = tagged_map(result)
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
      call_endpoint(eid, req_id, data)
      status, result = poll(eid, req_id, **kwargs)
      case status
      when 'rejected'
        raise RejectError.new(request_id: req_id, reject_message: result)
      when 'replied'
        decode_reply(result, return_type)
      when 'done'
        raise UnknownOutcomeError.new('Update result no longer available', request_id: req_id)
      else
        raise UnknownOutcomeError.new('Update polling deadline reached', request_id: req_id,
                                      cause_class: TimeoutError)
      end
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
        'paths' => paths,
        'ingress_expiry' => get_expiry_date
      }
      req_id, data = Request.sign_request(req, @identity, effective_id: canister_id)
      ret = read_state_endpoint(canister_id, data)
      if ['Invalid path requested.', 'Could not parse body as read request: invalid type: byte array, expected a sequence'].include?(ret)
        raise ProtocolError, 'Invalid read_state request'
      end

      cert = decode_cbor(tagged_map(decode_cbor(ret))['certificate'])
      tagged_map(cert)
      verify_certificate(cert, canister_id) if bls_verify
      cert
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
      status = nil
      cert = nil
      (timeout / delay).to_i.times do
        status, cert = request_status_raw(canister_id, req_id)
        break if %w[replied done rejected].include?(status)

        sleep(delay)
      end

      if status == 'replied'
        path = ['request_status', req_id, 'reply']
        res = IcAgent::Certificate.lookup(path, cert)
        [status, res]
      elsif status == 'rejected'
        path = ['request_status', req_id, 'reject_message']
        msg = IcAgent::Certificate.lookup(path, cert)
        [status, msg]
      else
        [status, nil]
      end
    end

    # Verify a BLS signature
    # The signature must be exactly 48 bytes (compressed G1 element)
    # The key must be exactly 96 bytes (compressed G2 element)
    def verify(cert, canister_id)
      signature_hex = IcAgent::Certificate.signature(cert).unpack1('H*')
      tree = IcAgent::Certificate.tree(cert)
      delegation = IcAgent::Certificate.delegation(cert)
      root_hash = IcAgent::Certificate.reconstruct(tree).unpack1('H*')
      msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + root_hash
      der_key = check_delegation(delegation, canister_id, true)
      public_key_hash = extract_der(der_key).unpack1('H*')

      public_key = BLS::PointG2.from_hex(public_key_hash)
      signature = BLS::PointG1.from_hex(signature_hex)
      BLS.verify(signature, msg, public_key)
    end

    # Check the delegation and return the corresponding root key.
    def check_delegation(delegation, effective_canister_id, disable_range_check)
      return @root_key unless delegation

      begin
        cert = CBOR.decode(delegation['certificate'])
      rescue CBOR::MalformedFormatError => e
        raise DecodeError.new('Invalid delegation certificate', cause_class: e.class), cause: nil
      end

      path = ['subnet', delegation['subnet_id'], 'canister_ranges']
      canister_range =  IcAgent::Certificate.lookup(path, cert)

      begin
        ranges = []
        ranges_json = CBOR.decode(canister_range).values[1]

        ranges_json.each do |range_json|
          range = {}
          range['low'] = Principal.from_hex(range_json[0])
          range['high'] = Principal.from_hex(range_json[1])
          ranges << range
        end

        if !disable_range_check && !principal_is_within_ranges(effective_canister_id, ranges)
          raise VerificationError, 'Certificate not authorized'
        end
      rescue VerificationError
        raise
      rescue StandardError => e
        raise VerificationError.new('Invalid canister ranges', cause_class: e.class), cause: nil
      end

      path = ['subnet', delegation['subnet_id'], 'public_key']
      IcAgent::Certificate.lookup(path, cert)
    end

    def principal_is_within_ranges(principal, ranges)
      ranges.each do |range|
        return true if range['low'].lt_eq(principal) && range['high'].gt_eq(principal)
      end
      false
    end

    # Extract the BLS public key from the DER buffer.
    def extract_der(der_buf)
      bls_der_prefix = [IcAgent::BLS_DER_PREFIX].pack('H*')
      expected_length = bls_der_prefix.bytesize + IcAgent::BLS_KEY_LENGTH
      if der_buf.bytesize != expected_length
        raise TypeError, "BLS DER-encoded public key must be #{expected_length} bytes long"
      end

      prefix = der_buf.byteslice(0, bls_der_prefix.bytesize)
      if prefix != bls_der_prefix
        raise TypeError, 'Invalid BLS DER prefix'
      end

      der_buf.byteslice(bls_der_prefix.bytesize..-1)
    end

    private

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
