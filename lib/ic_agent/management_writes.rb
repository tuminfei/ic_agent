# frozen_string_literal: true

require 'securerandom'

module IcAgent
  module Standards
    class Management
      # Return receipts so a caller can reconcile without re-submitting.
      def upload_chunk(id, bytes)
        raise ArgumentError, 'Expected a 1..1048576 byte chunk' unless bytes.is_a?(String) && bytes.bytesize.between?(1, 1 << 20)

        write('upload_chunk', id, 'chunk' => bytes.b)
      end

      def stored_chunks(id)
        write('stored_chunks', id)
      end

      def clear_chunk_store(id)
        write('clear_chunk_store', id)
      end

      def install_chunked_code(id, hashes:, module_hash:, store: nil, mode: :install, persistence: nil, arg: ''.b)
        raise ArgumentError, 'Invalid chunk count' unless hashes.is_a?(Array) && hashes.size.between?(1, 100)
        raise ArgumentError, 'Invalid mode' unless %i[install upgrade reinstall].include?(mode)
        raise ArgumentError, 'Expected binary argument' unless arg.is_a?(String) && arg.encoding == Encoding::BINARY

        upgrade = []
        unless persistence.nil?
          raise ArgumentError, 'Invalid upgrade persistence' unless mode == :upgrade && %i[keep replace].include?(persistence)

          upgrade = [{ 'skip_pre_upgrade' => [], 'wasm_memory_persistence' => [{ persistence.to_s => nil }] }]
        end
        write('install_chunked_code', id,
              'mode' => { mode.to_s => mode == :upgrade ? upgrade : nil },
              'store_canister' => store.nil? ? [] : [Principal.from_str(store).to_str],
              'chunk_hashes_list' => hashes.map { |h| { 'hash' => digest_bytes(h) } },
              'wasm_module_hash' => digest_bytes(module_hash), 'arg' => arg, 'sender_canister_version' => [])
      end

      def take_canister_snapshot(id, replace: nil)
        write('take_canister_snapshot', id, 'replace_snapshot' => replace.nil? ? [] : [snapshot_id(replace)],
              'sender_canister_version' => [], 'uninstall_code' => [])
      end

      def list_canister_snapshots(id)
        write('list_canister_snapshots', id)
      end

      def load_canister_snapshot(id, snapshot)
        write('load_canister_snapshot', id, 'snapshot_id' => snapshot_id(snapshot), 'sender_canister_version' => [])
      end

      def delete_canister_snapshot(id, snapshot)
        write('delete_canister_snapshot', id, 'snapshot_id' => snapshot_id(snapshot))
      end

      def read_canister_snapshot_metadata(id, snapshot)
        write('read_canister_snapshot_metadata', id, 'snapshot_id' => snapshot_id(snapshot))
      end

      def read_canister_snapshot_data(id, snapshot, offset:, length:, kind: :wasm_module)
        validate_window(kind, offset, length, 1 << 19)
        range = { 'offset' => offset, 'size' => length }
        write('read_canister_snapshot_data', id, 'snapshot_id' => snapshot_id(snapshot),
              'kind' => { kind.to_s => range })
      end

      # Stream an explicitly bounded window. A failed update is never retried.
      def download_snapshot(id, snapshot, io:, length:, offset: 0, kind: :wasm_module, chunk_size: 1 << 19)
        validate_window(kind, offset, length, 100 << 20)
        raise ArgumentError, 'Invalid chunk size' unless chunk_size.is_a?(Integer) && chunk_size.between?(1, 1 << 19)
        raise ArgumentError, 'Expected writable IO' unless io.respond_to?(:write)

        target = Principal.from_str(id).to_str.freeze
        snapshot = snapshot_id(snapshot).dup.freeze
        written = 0
        while written < length
          size = [chunk_size, length - written].min
          receipt = read_canister_snapshot_data(target, snapshot, offset: offset + written, length: size, kind: kind)
          result = receipt.wait
          record = result.is_a?(Array) && result.size == 1 && result.first
          value = record.is_a?(Hash) && record['value']
          chunk = value.is_a?(Hash) && value['chunk']
          unless chunk.is_a?(String) && chunk.encoding == Encoding::BINARY && chunk.bytesize == size
            raise ProtocolError.new('Unexpected snapshot segment', request_id: receipt.request_id)
          end

          raise IOError, 'Short snapshot write' unless io.write(chunk) == size

          written += size
        end
        written
      end

      private

      def validate_window(kind, offset, length, limit)
        raise ArgumentError, 'Invalid snapshot segment' unless %i[wasm_module wasm_memory stable_memory].include?(kind)
        return if offset.is_a?(Integer) && offset >= 0 && length.is_a?(Integer) &&
                  length.between?(1, limit) && offset + length <= 2**64

        raise ArgumentError, 'Invalid snapshot window'
      end

      def snapshot_id(value)
        bytes = value.is_a?(String) ? value.bytes : value
        unless bytes.is_a?(Array) && !bytes.empty? && bytes.all? { |v| v.is_a?(Integer) && v.between?(0, 255) }
          raise ArgumentError, 'Expected snapshot ID bytes'
        end

        bytes
      end

      def digest_bytes(value)
        raise ArgumentError, 'Expected a SHA-256 digest' unless value.is_a?(String) && value.bytesize == 32

        value.bytes
      end

      # These reads use update calls. A same-expiry request ID could replay a
      # stale inventory or snapshot result after an upload or deletion.
      def submitter_for(method)
        return @agent unless %w[stored_chunks read_canister_snapshot_metadata read_canister_snapshot_data].include?(method)
        return @agent unless @agent.is_a?(Agent) && @agent.nonce_factory.nil?

        reader = @agent.clone(freeze: false)
        reader.nonce_factory = -> { SecureRandom.random_bytes(16) }
        reader
      end

      def submission_options
        {}
      end

      def write(method, id, fields = {})
        route = Principal.from_str(id).to_str
        key = method == 'install_chunked_code' ? 'target_canister' : 'canister_id'
        operation, inputs, returns = Interface.new('ic').signature(method)
        raise ProtocolError, 'Expected management update' unless operation == :update_raw

        if method == 'read_canister_snapshot_data'
          returns = [Candid::BaseTypes.record('chunk' => Candid::BaseTypes.blob)]
        end
        schema = inputs.fetch(0).fields.dup
        %w[chunk arg].each { |name| schema[name] = Candid::BaseTypes.blob if schema.key?(name) }
        args = [{ type: Candid::BaseTypes.record(schema), value: fields.merge(key => route) }]
        sender = submitter_for(method)
        if %w[upload_chunk install_chunked_code upload_canister_snapshot_data].include?(method) && sender.is_a?(Agent) &&
           sender.method(:submit_update).owner == Agent
          sender.submit_update(@id, method, Candid.encode_bytes(args), returns, route, binary: true, **submission_options)
        else
          sender.submit_update(@id, method, Candid.encode(args), returns, route, **submission_options)
        end
      end
    end
  end
end

module IcAgent
  module Standards
    class Management
      ProxyPlan = Data.define(:method_name, :arguments, :max_cycles) do
        def inspect
          '#<IcAgent::Standards::Management::ProxyPlan>'
        end
        alias to_s inspect
      end
      PROXY_METHODS = %w[subnet_metrics flexible_http_request http_request ecdsa_public_key sign_with_ecdsa schnorr_public_key vetkd_public_key].freeze

      # Construct Candid for an application canister. No signing or dispatch.
      def proxy_request(method, arguments, max_cycles:)
        name = method.to_s.dup.freeze
        if %w[schnorr_public_key vetkd_public_key].include?(name)
          raise ArgumentError, 'Use the typed public key builder'
        end

        encode_proxy(name, arguments, max_cycles: max_cycles)
      end

      def encode_proxy(name, arguments, max_cycles:)
        unless PROXY_METHODS.include?(name) && max_cycles.is_a?(Integer) && max_cycles.positive? && arguments.is_a?(Hash)
          raise ArgumentError, 'Invalid management proxy plan'
        end
        if name == 'http_request' && arguments['pricing_version'] != [2]
          raise ArgumentError, 'Explicit Pricing V2 required'
        end
        if name == 'sign_with_ecdsa' && arguments.fetch('message_hash').size != 32
          raise ArgumentError, 'Expected a 32-byte message hash'
        end
        type = Interface.new('ic').signature(name)[1].first
        raise ArgumentError, 'Unknown management field' unless (arguments.keys - type.fields.keys).empty?

        ProxyPlan.new(name.dup.freeze, Candid.encode_bytes([{ type: type, value: arguments }]).freeze, max_cycles)
      end

      private :encode_proxy

      def decode_proxy(plan, bytes)
        unless plan.is_a?(ProxyPlan) && PROXY_METHODS.include?(plan.method_name) &&
               bytes.is_a?(String) && bytes.encoding == Encoding::BINARY && bytes.bytesize <= 4_194_304
          raise ArgumentError, 'Invalid management response'
        end
        returns = Interface.new('ic').signature(plan.method_name).last
        result = Candid.decode_bytes(bytes, returns, exact_arity: true).fetch(0).fetch('value')
        case plan.method_name
        when 'schnorr_public_key'
          input = Interface.new('ic').signature(plan.method_name)[1]
          request = Candid.decode_bytes(plan.arguments, input, exact_arity: true).first.fetch('value')
          algorithm = request.fetch('key_id').fetch('algorithm')
          key = result.fetch('public_key')
          valid = algorithm.key?('ed25519') ? key.size == 32 : key.size == 33 && [2, 3].include?(key.first)
          raise ProtocolError, 'Malformed Schnorr response' unless valid && result.fetch('chain_code').size == 32
        when 'vetkd_public_key'
          raise ProtocolError, 'Malformed VetKD response' unless result.fetch('public_key').size == 96
        end
        result
      end

      def self.log_memory_limit(bytes)
        unless bytes.is_a?(Integer) && (bytes.zero? || bytes.between?(4096, 2_097_152))
          raise ArgumentError, 'Expected zero or 4096..2097152 log bytes'
        end
        bytes
      end
    end

    class CyclesWallet < Service
      def balance(legacy: false)
        @wallet ||= Canister.new(@agent, @id, Common::CyclesWallet::DID_FILE)
        @wallet.invoke(legacy ? :wallet_balance : :wallet_balance128).first.fetch('amount')
      end
    end
  end
end

module IcAgent
  module Standards
    class Management
      # Does not submit update_settings. Only report requested changes.
      def self.settings_diff(current, desired)
        raise ArgumentError unless current.is_a?(Hash) && desired.is_a?(Hash)
        desired.each_with_object({}) do |(name, value), changes|
          case name
          when 'log_memory_limit' then log_memory_limit(value)
          when 'status_visibility'
            raise ArgumentError unless [{ 'public' => nil }, { 'controllers' => nil }].include?(value)
          else raise ArgumentError, 'Unsupported setting'
          end
          changes[name] = [current.fetch(name), value] unless current.fetch(name) == value
        end
      end
    end

    class CyclesWallet
      def version
        value = read_wallet(:wallet_api_version).fetch(0)
        raise ProtocolError unless value.is_a?(String) && value.match?(/\A\d+\.\d+\.\d+\z/)
        value
      end

      def current_balance
        balance(legacy: legacy_wallet?)
      end

      def controllers
        read_wallet(:get_controllers).fetch(0)
      end

      def custodians
        read_wallet(:get_custodians).fetch(0)
      end

      def events(from:, to:)
        range = wallet_range(from, to)
        read_wallet(legacy_wallet? ? :get_events : :get_events128, [range]).fetch(0)
      end

      def managed_canisters(from:, to:)
        read_wallet(:list_managed_canisters, wallet_range(from, to))
      end

      private

      def legacy_wallet?
        (version.split('.').map(&:to_i) <=> [0, 3, 0]).negative?
      end

      def wallet_range(first, last)
        raise ArgumentError unless first.is_a?(Integer) && last.is_a?(Integer) &&
                                   first >= 0 && last < 2**32 && (last - first).between?(1, 1000)
        { 'from' => [first], 'to' => [last] }
      end

      def read_wallet(name, *args)
        @wallet ||= Canister.new(@agent, @id, Common::CyclesWallet::DID_FILE)
        @wallet.invoke(name, *args)
      end
    end
  end
end

module IcAgent
  module Standards
    class Management
      # This creates arguments for a caller-controlled proxy. Key availability
      # must be established by the application on the target subnet.
      def ecdsa_key_request(name:, curve:, path:, max_cycles:)
        raise ArgumentError unless %i[secp256k1 secp256r1].include?(curve)
        raise ArgumentError unless name.is_a?(String) && name.bytesize.between?(1, 255)
        raise ArgumentError unless path.is_a?(Array) && path.length <= 255
        components = path.map do |part|
          raise ArgumentError unless part.is_a?(String) && part.encoding == Encoding::BINARY && part.bytesize <= 255

          part.bytes
        end
        key = { 'name' => name, 'curve' => { curve.to_s => nil } }
        proxy_request(:ecdsa_public_key, { 'key_id' => key, 'canister_id' => [], 'derivation_path' => components },
                      max_cycles: max_cycles)
      end

      def schnorr_key_request(name:, algorithm:, path:, max_cycles:, canister_id: nil)
        raise ArgumentError unless %i[ed25519 bip340secp256k1].include?(algorithm)
        raise ArgumentError unless path.is_a?(Array) && path.length <= 255

        args = key_target(name, canister_id)
        args['key_id']['algorithm'] = { algorithm.to_s => nil }
        args['derivation_path'] = path.map do |part|
          raise ArgumentError unless part.is_a?(String) && part.encoding == Encoding::BINARY && part.bytesize <= 255

          part.bytes
        end
        encode_proxy('schnorr_public_key', args, max_cycles: max_cycles)
      end

      def vetkd_key_request(name:, context:, max_cycles:, canister_id: nil)
        raise ArgumentError unless context.is_a?(String) && context.encoding == Encoding::BINARY && context.bytesize <= 65_536

        args = key_target(name, canister_id)
        args['key_id']['curve'] = { 'bls12_381_g2' => nil }
        args['context'] = context.bytes
        encode_proxy('vetkd_public_key', args, max_cycles: max_cycles)
      end

      def key_target(name, canister_id)
        raise ArgumentError unless name.is_a?(String) && name.bytesize.between?(1, 255)
        unless canister_id.nil?
          raise ArgumentError unless canister_id.is_a?(String) && canister_id.bytesize.between?(1, 63)
          principal = Principal.from_str(canister_id)
          raise ArgumentError unless principal.bytes.bytesize.between?(1, 29) && principal.bytes.getbyte(-1) == 1

          id = principal.to_str
        end
        { 'key_id' => { 'name' => name }, 'canister_id' => id ? [id] : [] }
      rescue RuntimeError, ArgumentError
        raise ArgumentError, 'Invalid key name or canister target', cause: nil
      end
      private :key_target

      def subnet_counters(plan, bytes)
        raise ArgumentError unless plan.is_a?(ProxyPlan) && plan.method_name == 'subnet_metrics'

        decode_proxy(plan, bytes).freeze
      end
    end
  end
end
