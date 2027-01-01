# frozen_string_literal: true

module IcAgent
  # No transport or authority to execute a wallet action. Applications must
  # bind the JSON-RPC channel to the intended signer and origin.
  class SignerCall
    def initialize(canister_id:, sender:, method:, arg:)
      @id = Principal.from_str(canister_id).to_str.freeze
      @sender = Principal.from_str(sender).to_str.freeze
      raise ArgumentError if @id == 'aaaaa-aa' || @sender == Principal.anonymous.to_str
      raise ArgumentError unless method.is_a?(String) && method.match?(/\A[A-Za-z_][A-Za-z_0-9]{0,254}\z/)
      raise ArgumentError unless arg.is_a?(String) && arg.encoding == Encoding::BINARY &&
                                 arg.bytesize <= 2 << 20 && arg.start_with?('DIDL')

      @method = method.encode(Encoding::UTF_8).freeze
      @arg = arg.dup.freeze
      @nonce = SecureRandom.random_bytes(32).freeze
      @permission_id = []
      @permission_lock = Mutex.new
      @id_token = SecureRandom.uuid.freeze
      freeze
    end

    def permissions
      token = SecureRandom.uuid.freeze
      @permission_lock.synchronize { @permission_id.replace([token]) }
      { 'jsonrpc' => '2.0', 'id' => token, 'method' => 'icrc25_permissions' }
    end

    # After a grant, issue a fresh permissions query on the same channel.
    # A grant response is not an approval or a permissions query response.
    def request_permissions
      @permission_lock.synchronize { @permission_id.clear }
      { 'jsonrpc' => '2.0', 'id' => SecureRandom.uuid, 'method' => 'icrc25_request_permissions',
        'params' => { 'scopes' => [{ 'method' => 'icrc49_call_canister' }] } }
    end

    def call_permitted?(permissions)
      permitted?(permissions, @permission_lock.synchronize { @permission_id.first })
    end

    def permitted?(permissions, token)
      raise VerificationError unless token

      data = result(permissions, token)
      scopes = data['scopes'] if data.is_a?(Hash)
      raise VerificationError unless scopes.is_a?(Array) && scopes.all? { |s| s.is_a?(Hash) }
      matches = scopes.select { |s| s['scope'] == { 'method' => 'icrc49_call_canister' } }
      raise VerificationError if matches.size > 1

      matches.size == 1 && matches.first['state'] == 'granted'
    end

    private :permitted?

    def request(permissions)
      token = @permission_lock.synchronize { @permission_id.first }
      raise VerificationError unless permitted?(permissions, token)

      @permission_lock.synchronize do
        raise VerificationError unless @permission_id.first.equal?(token)

        @permission_id.clear
      end

      { 'jsonrpc' => '2.0', 'id' => @id_token + '-call', 'method' => 'icrc49_call_canister',
        'params' => { 'sender' => @sender, 'canisterId' => @id, 'method' => @method,
                      'arg' => Base64.strict_encode64(@arg), 'nonce' => Base64.strict_encode64(@nonce) } }
    end

    # ICRC-21 is an update. Return only arguments for explicit submission.
    def consent_arguments(language: 'en')
      raise ArgumentError unless language.is_a?(String) && language.match?(/\A[a-z]{2}(-[A-Z]{2})?\z/)

      { 'method' => @method, 'arg' => @arg,
        'user_preferences' => { 'metadata' => { 'language' => language, 'utc_offset_minutes' => [] }, 'device_spec' => [] } }
    end

    # Only a proven reply is returned. It may still contain a business error.
    def verified_reply(response, root_key: IcAgent::IC_ROOT_KEY)
      data = result(response, @id_token + '-call')
      content = Certification.decode(decode(data.fetch('contentMap')), max_items: 64).value
      expected = { 'request_type' => 'call', 'canister_id' => Principal.from_str(@id).bytes,
                   'sender' => Principal.from_str(@sender).bytes, 'method_name' => @method, 'arg' => @arg, 'nonce' => @nonce }
      expiry = content.fetch('ingress_expiry')
      raise VerificationError unless expiry.is_a?(Integer) && expiry.between?(1, 2**64 - 1)
      raise VerificationError unless content == expected.merge('ingress_expiry' => expiry)
      raise VerificationError unless expected.all? { |k, v| content[k].encoding == v.encoding }
      id = Utils.to_request_id(content)
      cert = Certification.decode(decode(data.fetch('certificate')), max_items: 16_384)
      Certification.new(root_key).verify!(cert, @id)
      path = ['request_status', id]
      raise VerificationError unless Certificate.lookup_result(path + ['status'], cert) == [:found, 'replied'.b]

      status, reply = Certificate.lookup_result(path + ['reply'], cert)
      raise VerificationError unless status == :found && reply.is_a?(String)

      reply.b.freeze
    rescue StandardError
      raise VerificationError, 'Unverified signer result', cause: nil
    end

    def inspect
      '#<IcAgent::SignerCall>'
    end
    alias to_s inspect

    private

    def result(response, id)
      raise VerificationError unless response.is_a?(Hash) && response['jsonrpc'] == '2.0' &&
                                     response['id'] == id && !response.key?('error')

      raise VerificationError unless response.key?('result')

      response['result']
    end

    def decode(value)
      raise VerificationError unless value.is_a?(String) && value.bytesize <= 4 << 20
      Base64.strict_decode64(value)
    end
  end
end

module IcAgent
  class SignerCall
    # Separate application approval from wallet permission discovery.
    def preview
      { sender: @sender, canister_id: @id, method: @method,
        argument_sha256: Digest::SHA256.hexdigest(@arg).freeze, bytes: @arg.bytesize }.freeze
    end

    def approve(timeout: 60)
      raise ArgumentError unless timeout.is_a?(Integer) && timeout.between?(1, 300) && block_given?
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      raise VerificationError unless yield(preview).equal?(true)

      Approval.send(:new, self, deadline)
    end

    class Approval
      def initialize(call, deadline)
        @call = call
        @deadline = deadline
        @mutex = Mutex.new
      end

      def close
        @mutex.synchronize { @call = nil }
      end

      def request(permissions)
        @mutex.synchronize do
          raise VerificationError unless @call
          raise TimeoutError if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= @deadline

          # A denial or malformed reply also invalidates this approval.
          call = @call
          @call = nil
          result = call.request(permissions)
          Ractor.make_shareable(result)
          raise TimeoutError if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= @deadline

          result
        end
      end

      def inspect
        '#<IcAgent::SignerCall::Approval>'
      end

      private_class_method :new, :allocate

      private

      def initialize_copy(_original)
        raise ::TypeError, 'Approval cannot be duplicated'
      end
    end
  end
end
