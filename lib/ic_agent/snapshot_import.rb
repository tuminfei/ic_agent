# frozen_string_literal: true

require 'tempfile'
require 'json'
require 'digest'

module IcAgent
  module Standards
    class Management
      # Upload always creates a new snapshot. Loading it is a separate operation.
      def upload_canister_snapshot_metadata(id, metadata)
        write('upload_canister_snapshot_metadata', id, snapshot_fields(metadata))
      end

      def upload_canister_snapshot_data(id, snapshot, bytes, kind:, offset: 0)
        unless bytes.is_a?(String) && bytes.encoding == Encoding::BINARY && bytes.bytesize.between?(1, 1 << 20)
          raise ArgumentError, 'Expected 1..1048576 binary bytes'
        end
        if kind == :wasm_chunk
          raise ArgumentError, 'A stored chunk has no offset' unless offset == 0

          tag = { 'wasm_chunk' => nil }
        else
          validate_window(kind, offset, bytes.bytesize, 1 << 20)
          tag = { kind.to_s => { 'offset' => offset } }
        end
        write('upload_canister_snapshot_data', id, 'snapshot_id' => snapshot_id(snapshot),
              'kind' => tag, 'chunk' => bytes)
      end

      def read_snapshot_chunk(id, snapshot, digest)
        write('read_canister_snapshot_data', id, 'snapshot_id' => snapshot_id(snapshot),
              'kind' => { 'wasm_chunk' => { 'hash' => digest_bytes(digest) } })
      end

      def import_snapshot(id, metadata:, sources:, checkpoint:, chunk_size: 1 << 19)
        fields = snapshot_fields(metadata)
        SnapshotImport.new(@agent, id, checkpoint, chunk_size).run(fields, metadata.fetch('wasm_chunk_store', []), sources)
      end

      private

      def snapshot_fields(metadata)
        raise ArgumentError, 'Snapshot replacement is not supported' unless metadata.fetch('replace_snapshot', []) == []

        fields = %w[wasm_module_size wasm_memory_size stable_memory_size certified_data global_timer
                    on_low_wasm_memory_hook_status globals].to_h { |key| [key, metadata.fetch(key)] }
        fields['globals'] = fields['globals'].map do |entry|
          next entry if entry.is_a?(Hash)
          raise ArgumentError, 'Missing snapshot global' unless entry.is_a?(Array) && entry.size == 1

          entry.first
        end
        fields.merge('replace_snapshot' => [])
      end

      # Only the importer owns this agent. Persist the signed ID before any HTTP dispatch.
      module Journal
        private

        def submit(route, id, envelope, &guard)
          @record_id.call(id)
          super
        end
      end
      private_constant :Journal

      class SnapshotImport
        KINDS = %i[wasm_module wasm_memory stable_memory].freeze

        def initialize(agent, id, path, size)
          raise ArgumentError, 'Expected built-in Agent' unless agent.instance_of?(Agent)
          raise ArgumentError, 'Invalid segment size' unless size.is_a?(Integer) && size.between?(1, 1 << 19)

          @path = File.expand_path(path)
          @target = Principal.from_str(id).to_str
          @size = size
          @agent = agent.clone(freeze: false)
          @agent.nonce_factory ||= -> { SecureRandom.random_bytes(16) }
          @reader = Management.new(@agent)
          writer = @agent.clone(freeze: false)
          writer.extend(Journal)
          writer.instance_variable_set(:@record_id, ->(request) { save('pending' => request.unpack1('H*')) })
          @writer = Management.new(writer)
        end

        def run(fields, store, sources)
          File.open("#{@path}.lock", File::RDWR | File::CREAT, 0o600) do |lock|
            raise IOError, 'Snapshot import already active' unless lock.flock(File::LOCK_EX | File::LOCK_NB)

            @fields = fields
            @store = store
            @sources = sources
            Tempfile.create('segment-digests', binmode: true) do |hashes|
              prepare(hashes)
              create unless @state['snapshot']
              snapshot = @state.fetch('snapshot')
              segments.with_index do |(kind, offset, bytes), i|
                raise ArgumentError, 'Source changed' unless Digest::SHA256.digest(bytes) == hashes.read(32)

                if i >= @state.fetch('next')
                  wait_for('upload_canister_snapshot_data') do
                    @writer.upload_canister_snapshot_data(@target, snapshot, bytes, kind: kind, offset: offset)
                  end
                  # Persist the confirmed write before the separate readback. A restart
                  # rechecks every confirmed segment, even after request status expires.
                  save('next' => i + 1, 'pending' => nil)
                end
                verify(snapshot, kind, offset, bytes)
              end
              raise ArgumentError, 'Source changed' unless hashes.eof?

              snapshot.pack('C*').freeze
            end
          end
        end

        private

        def prepare(hashes)
          raise ArgumentError, 'Unexpected source' unless (@sources.keys - KINDS - [:wasm_chunk]).empty?

          digest = Digest::SHA256.new
          segments.each do |_, _, bytes|
            hash = Digest::SHA256.digest(bytes)
            hashes.write(hash)
            digest.update(hash)
          end
          count = hashes.pos / 32
          hashes.rewind
          # Bind the exact wire values, including f32/f64 globals that JSON cannot represent.
          type = Interface.new('ic').signature('upload_canister_snapshot_metadata')[1].fetch(0)
          wire = Candid.encode_bytes([{ type: type, value: @fields.merge('canister_id' => @target) }])
          binding = [@target, @agent.get_principal.to_str, Digest::SHA256.hexdigest(@agent.root_key),
                     @size, Digest::SHA256.hexdigest(wire), digest.hexdigest]
          fingerprint = Digest::SHA256.hexdigest(JSON.generate(binding))
          @state = { 'binding' => fingerprint, 'next' => 0 }
          return unless File.exist?(@path)

          state = JSON.parse(File.binread(@path))
          raise ArgumentError, 'Incompatible checkpoint' unless valid_state?(state, fingerprint, count)

          @state = state
        end

        def valid_state?(state, fingerprint, count)
          return false unless state.is_a?(Hash) && state.key?('pending') && state['binding'] == fingerprint

          index = state['next']
          return false unless index.is_a?(Integer) && index.between?(0, count)

          pending = state['pending']
          unless pending.nil?
            return false unless index < count && pending.is_a?(String) && pending.match?(/\A[0-9a-f]{64}\z/)
          end
          # A checkpoint is first written for a signed metadata request, never before.
          return index.zero? && !pending.nil? unless state.key?('snapshot')

          snapshot = state['snapshot']
          snapshot.is_a?(Array) && !snapshot.empty? && snapshot.all? { |n| n.is_a?(Integer) && n.between?(0, 255) }
        end

        def segments
          return enum_for(__method__) unless block_given?

          KINDS.each do |kind|
            length = @fields.fetch("#{kind}_size")
            minimum = kind == :wasm_module ? 1 : 0
            raise ArgumentError, 'Invalid source size' unless length.is_a?(Integer) && length.between?(minimum, (1 << 64) - 1)
            next if length.zero? && !@sources.key?(kind)

            io = @sources.fetch(kind)
            io.rewind
            0.step(length - 1, @size) do |offset|
              n = [@size, length - offset].min
              data = io.read(n)
              raise IOError, 'Short snapshot source' unless data && data.bytesize == n

              yield [kind, offset, data.b]
            end
            raise IOError, 'Oversized snapshot source' if io.read(1)
          end
          chunks = @sources.fetch(:wasm_chunk, [])
          raise ArgumentError, 'Chunk inventory mismatch' unless chunks.length == @store.length

          chunks.each_with_index do |io, i|
            io.rewind
            bytes = io.read((1 << 20) + 1)
            unless bytes && bytes.bytesize.between?(1, 1 << 20) && Digest::SHA256.digest(bytes).bytes == @store[i].fetch('hash')
              raise ArgumentError, 'Invalid stored chunk'
            end
            yield [:wasm_chunk, 0, bytes.b]
          end
        end

        def save(changes)
          state = @state.merge(changes)
          dir = File.dirname(@path)
          Tempfile.create('snapshot', dir) do |file|
            file.write(JSON.generate(state))
            file.fsync
            File.rename(file.path, @path)
            File.open(dir, &:fsync)
          end
          @state = state
        end

        def wait_for(method)
          if (pending = @state['pending'])
            returns = Interface.new('ic').signature(method).last
            @agent.resume_update(@target, [pending].pack('H*'), returns).wait
          else
            yield.wait
          end
        end

        def create
          reply = wait_for('upload_canister_snapshot_metadata') do
            @writer.upload_canister_snapshot_metadata(@target, @fields)
          end
          id = reply.dig(0, 'value', 'snapshot_id')
          raise ProtocolError, 'Missing snapshot ID' unless id.is_a?(Array) && !id.empty?

          save('snapshot' => id, 'pending' => nil)
        end

        def verify(snapshot, kind, offset, bytes)
          receipt = if kind == :wasm_chunk
                      @reader.read_snapshot_chunk(@target, snapshot, Digest::SHA256.digest(bytes))
                    else
                      @reader.read_canister_snapshot_data(@target, snapshot, kind: kind, offset: offset, length: bytes.bytesize)
                    end
          return if receipt.wait.dig(0, 'value', 'chunk') == bytes

          raise VerificationError.new('Snapshot readback differs', request_id: receipt.request_id)
        end
      end
      private_constant :SnapshotImport
    end
  end
end
