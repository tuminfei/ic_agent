# frozen_string_literal: true

module IcAgent
  class SignedEnvelope
    attr_reader :request_id, :ingress_expiry, :sender, :canister_id

    Leaf = Data.define(:der_pubkey)
    private_constant :Leaf

    def initialize(bytes, canister_id:, sender:, request_id:, method_name: nil, argument_hash: nil, root_key: IcAgent::IC_ROOT_KEY, delegation_age: 14 * 86_400)
      raise ArgumentError unless binary?(bytes) && bytes.bytesize.between?(1, 2 << 20)

      @bytes = bytes.b.freeze
      envelope = CBOR.decode(@bytes, max_items: 32_768)
      envelope = envelope.value if envelope.is_a?(CBOR::Tagged) && envelope.tag == 55_799
      keys!(envelope, %w[content sender_pubkey sender_sig], %w[sender_delegation])
      content = envelope.fetch('content')
      target = Principal.from_str(canister_id).bytes
      raise ArgumentError unless target.bytesize.between?(1, 29) && Principal.new(bytes: target).to_str == canister_id

      validate_content(content, target, method_name, argument_hash, request_id)
      root = envelope.fetch('sender_pubkey')
      raise ArgumentError unless binary?(root) && root.bytesize.between?(1, 4096)
      if content.key?('sender_info')
        keys!(content['sender_info'], %w[info signer sig])
        raise ArgumentError unless envelope.key?('sender_delegation')
      end
      principal = Principal.self_authenticating(root)
      raise ArgumentError unless binary?(content['sender']) && content['sender'] == principal.bytes && principal.to_str == sender

      @ingress_expiry = content.fetch('ingress_expiry')
      @request_id = Utils.to_request_id(content).freeze
      raise ArgumentError unless @request_id == request_id || is_a?(SignedStatus)

      key = envelope.key?('sender_delegation') ? delegated_key(root, envelope['sender_delegation'], target, content['sender_info'], root_key, delegation_age) : root
      signature = envelope.fetch('sender_sig')
      raise ArgumentError unless binary?(signature) && Signing.verify(key, IC_REQUEST_DOMAIN_SEPARATOR + @request_id, signature)

      now = Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)
      raise ArgumentError unless @ingress_expiry.is_a?(Integer) && @ingress_expiry.between?(now + 1, now + 300_000_000_000)

      @sender = principal.to_str.freeze
      @canister_id = Principal.new(bytes: target).to_str.freeze
      freeze
    rescue StandardError
      raise VerificationError, "Invalid, mismatched or expired signed #{kind}", cause: nil
    end

    def to_bytes
      @bytes
    end

    def inspect
      "#<#{self.class}>"
    end
    alias to_s inspect

    private

    def validate_content(content, target, method_name, argument_hash, _id)
      keys!(content, %w[request_type canister_id method_name sender arg ingress_expiry], %w[nonce sender_info])
      if content.key?('nonce')
        raise ArgumentError unless binary?(content['nonce']) && content['nonce'].bytesize <= 32
      end
      raise ArgumentError unless text?(content['request_type']) && content['request_type'] == kind
      raise ArgumentError unless text?(content['method_name']) && content['method_name'] == method_name
      raise ArgumentError unless binary?(content['arg'])
      raise ArgumentError unless binary?(content['canister_id']) && content['canister_id'] == target

      @method_name = content['method_name'].freeze
      @argument_hash = Digest::SHA256.digest(content['arg']).freeze
      raise ArgumentError unless @argument_hash == argument_hash
    end

    def binary?(value)
      value.is_a?(String) && value.encoding == Encoding::BINARY
    end

    def text?(value)
      value.is_a?(String) && value.encoding == Encoding::UTF_8
    end

    def keys!(map, required, optional = [])
      raise ArgumentError unless map.is_a?(Hash) && map.keys.all? { |key| text?(key) }
      raise ArgumentError unless (required - map.keys).empty? && (map.keys - required - optional).empty?
    end

    def delegated_key(root, chain, target, attributes, root_key, delegation_age)
      raise ArgumentError unless chain.is_a?(Array) && chain.length.between?(1, 20)

      chain.each do |link|
        keys!(link, %w[delegation signature])
        data = link.fetch('delegation')
        keys!(data, %w[pubkey expiration], %w[targets permissions])
        raise ArgumentError unless binary?(link['signature']) && binary?(data['pubkey'])
        raise ArgumentError unless data['expiration'].is_a?(Integer) && data['expiration'] >= @ingress_expiry
        raise ArgumentError if data.key?('permissions') && !text?(data['permissions'])
        raise ArgumentError if kind == 'call' && data['permissions'] == 'queries'
        next unless data.key?('targets')

        targets = data['targets']
        raise ArgumentError unless targets.is_a?(Array) && targets.all? { |t| binary?(t) } && targets.include?(target)
      end
      leaf = Leaf.new(chain.last.fetch('delegation').fetch('pubkey'))
      delegation = { 'publicKey' => root, 'delegations' => chain }
      if attributes
        CertifiedIdentity.new(leaf, delegation, sender_info: attributes, root_key: root_key, delegation_age: delegation_age)
      elsif kind == 'read_state' && chain.first.fetch('signature').bytesize != 64
        CanisterDelegation.new(leaf, delegation, root_key: root_key, delegation_age: delegation_age)
      else
        DelegateIdentity.new(leaf, delegation)
      end
      leaf.der_pubkey
    end
  end

  class SignedQuery < SignedEnvelope
    attr_reader :method_name, :argument_hash

    private

    def kind
      'query'
    end
  end

  class Agent
    def sign_query(canister_id, method_name, bytes)
      operation_copy.build_signed_query(canister_id, method_name, bytes)
    end

    def build_signed_query(canister_id, method_name, bytes)
      raise ArgumentError, 'Expected binary arguments' unless bytes.is_a?(String) && bytes.encoding == Encoding::BINARY

      target = Principal.from_str(canister_id)
      raise ArgumentError, 'Management routes are not supported' if target.bytes.empty?
      raise ArgumentError, 'Expected authenticated sender' if get_principal.bytes == Principal.anonymous.bytes

      expiry = get_expiry_date
      if @identity.is_a?(DelegateIdentity)
        expiry = [expiry, *@identity.delegations.map { |link| link.fetch('delegation').fetch('expiration') }].min
      end
      content = { 'request_type' => 'query', 'canister_id' => target.bytes, 'method_name' => method_name,
                  'sender' => get_principal.bytes, 'arg' => bytes.b, 'ingress_expiry' => expiry }
      id, wire = Request.sign_request(content, signing_identity, root_key: @root_key)
      inspect_signed_query(wire, canister_id: canister_id, method_name: method_name, sender: get_principal.to_str,
                                 argument_hash: Digest::SHA256.digest(bytes), request_id: id)
    end

    protected :build_signed_query

    def inspect_signed_query(bytes, **expected)
      SignedQuery.new(bytes, **expected, root_key: @root_key, delegation_age: delegation_age)
    end

    def query_signed(bytes, **expected)
      reader = operation_copy
      raise VerificationError, 'Signed queries require response verification' unless reader.verify_query_signatures?

      query = SignedQuery.new(bytes, **expected, root_key: reader.root_key, delegation_age: delegation_age)
      reader.dispatch_signed_query(query)
    end

    protected

    def dispatch_signed_query(query)
      @signed_relay = true
      @binary_call = true
      lifetime = -> { (query.ingress_expiry - Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)) / 1e9 }
      deadline = monotonic + [lifetime.call, configured_timeout(:query)].compact.min
      @query_budget = lambda do
        remaining = [deadline - monotonic, lifetime.call].min
        raise TimeoutError, 'Signed query expired' unless remaining.positive?

        remaining
      end
      Timeout.timeout(@query_budget.call) do
        verified_query_reply(query.canister_id, query.request_id, query.to_bytes, nil)
      end
    rescue Timeout::Error
      raise TimeoutError.new('Signed query expired', request_id: query.request_id), cause: nil
    rescue Error => e
      raise e.with_request_id(query.request_id), cause: nil
    end
  end
end
