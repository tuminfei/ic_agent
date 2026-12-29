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

      private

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

      # stored_chunks is an update. Same-expiry calls can otherwise return
      # an old inventory after a confirmed upload. Scope the nonce to this
      # read so neither the shared Agent nor other writes change policy.
      def submitter_for(method)
        return @agent unless method == 'stored_chunks' && @agent.is_a?(Agent) && @agent.nonce_factory.nil?

        reader = @agent.clone(freeze: false)
        reader.nonce_factory = -> { SecureRandom.random_bytes(16) }
        reader
      end

      def write(method, id, fields = {})
        route = Principal.from_str(id).to_str
        key = method == 'install_chunked_code' ? 'target_canister' : 'canister_id'
        operation, inputs, returns = Interface.new('ic').signature(method)
        raise ProtocolError, 'Expected management update' unless operation == :update_raw

        schema = inputs.fetch(0).fields.dup
        %w[chunk arg].each { |name| schema[name] = Candid::BaseTypes.blob if schema.key?(name) }
        payload = Candid.encode([{ type: Candid::BaseTypes.record(schema), value: fields.merge(key => route) }])
        submitter_for(method).submit_update(@id, method, payload, returns, route)
      end
    end
  end
end
