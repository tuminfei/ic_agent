# frozen_string_literal: true

module IcAgent
  module Standards
    class Ledger
      # Experimental. Verify the entire suffix before exposing any block.
      def certified_blocks(count:, bytes: 4_194_304, requests: 20)
        raise ArgumentError, 'Expected built-in Agent' unless @agent.instance_of?(Agent)

        copy = @agent.send(:operation_copy)
        raise VerificationError, 'Signed query verification required' unless copy.verify_query_signatures?

        # Archive callbacks are untrusted. Never sign their queries as the caller.
        copy.identity = Identity.anonymous
        reader = BudgetReader.new(copy, bytes)
        verifier = copy.send(:certification)
        ChainReplay.new(reader, @id, verifier).replay(count: count, bytes: bytes, requests: requests)
      end

      # The saved position must be included in this independently verified
      # suffix. Never skip a gap or trust the checkpoint in place of a proof.
      def certified_since(position, count:, bytes: 4_194_304, requests: 20)
        unless position.nil?
          unless position.is_a?(Hash) && position.fetch('ledger', nil) == @id &&
                 position.fetch('index', nil).is_a?(Integer) && position['index'] >= 0 &&
                 position.fetch('hash', nil).is_a?(String) && position['hash'].b.match?(/\A[0-9a-f]{64}\z/)
            raise VerificationError, 'Invalid ledger checkpoint'
          end
          index = position.fetch('index')
          digest = position.fetch('hash').dup
        end
        rows = certified_blocks(count: count, bytes: bytes, requests: requests)
        hash = ->(value) { ChainReplay.block_hash(value).unpack1('H*') }
        if position
          offset = rows.index { |i, _| i == index }
          unless offset && hash.call(rows[offset].last) == digest
            raise VerificationError, 'Checkpoint not present in certified suffix'
          end
        end
        last, block = rows.last
        checkpoint = { 'ledger' => @id.dup.freeze, 'index' => last, 'hash' => hash.call(block).freeze }.freeze
        [position ? rows.drop(offset + 1).freeze : rows, checkpoint]
      end

      # Atomically persist the supplied position with your business changes.
      # A failed callback stops iteration. Never fall back to a partial suffix.
      def sync_verified(position, network:, storage: :memory, max_blocks: 10_000, page_size: 100, bytes: 16_777_216, requests: 200)
        raise ArgumentError unless block_given? && @agent.instance_of?(Agent)
        raise ArgumentError unless network.is_a?(String) && network.match?(/\A[a-zA-Z0-9_.-]{1,64}\z/)
        raise ArgumentError unless max_blocks.is_a?(Integer) && max_blocks.between?(1, 100_000)
        raise ArgumentError unless page_size.is_a?(Integer) && page_size.between?(1, 1000)

        copy = @agent.send(:operation_copy)
        raise VerificationError unless copy.verify_query_signatures?
        copy.identity = Identity.anonymous
        scope = { 'ledger' => @id.dup.freeze, 'network' => network.dup.freeze,
                  'root' => Digest::SHA256.hexdigest(copy.root_key).freeze }
        unless position.nil?
          raise VerificationError unless position.is_a?(Hash) && scope.all? { |k, v| position[k] == v }
          raise VerificationError unless position['index'].is_a?(Integer) && position['index'] >= 0
          raise VerificationError unless position['hash'].is_a?(String) && position['hash'].b.match?(/\A[0-9a-f]{64}\z/)
          position = scope.merge('index' => position['index'], 'hash' => position['hash'].dup.freeze).freeze
        end
        start = position ? position['index'] : 0
        reader = BudgetReader.new(copy, bytes)
        replay = ChainReplay.new(reader, @id, copy.send(:certification))
        raise ArgumentError unless %i[memory temporary_file].include?(storage)
        options = { count: max_blocks, bytes: bytes, requests: requests, start: start, page_size: page_size }
        deliver = lambda do |index, block, verified_hash|
          hash = verified_hash.unpack1('H*').freeze
          if position && index == start
            raise VerificationError, 'Ledger fork' unless hash == position['hash']
            next
          end

          candidate = scope.merge('index' => index, 'hash' => hash).freeze
          yield block, candidate
          position = candidate
        end
        if storage == :temporary_file
          require 'tempfile'
          Tempfile.create(anonymous: true, binmode: true) do |file|
            replay.replay(**options, spool: file, &deliver)
          end
        else
          replay.replay(**options, &deliver)
        end
        position
      end

      # Count every Candid reply, including callback metadata, before decoding.
      class BudgetReader
        def initialize(agent, bytes)
          @agent = agent
          @remaining = bytes
        end

        def query_raw(id, method, hex, returns, route)
          raw = @agent.query_bytes(id, method, [hex].pack('H*'), route)
          @remaining -= raw.bytesize
          raise VerificationError, 'Reply budget exceeded' if @remaining.negative?

          begin
            Candid.decode_bytes(raw, returns)
          rescue StandardError => e
            raise DecodeError.new('Invalid ICRC-3 reply', cause_class: e.class), cause: nil
          end
        end
      end

      class ChainReplay
        Error = VerificationError

        def self.block_hash(value)
          new(nil, nil, nil).digest(value)
        end

        def initialize(agent, ledger, verifier)
          @verifier = verifier
          @agent = agent
          @ledger = ledger
        end

        def replay(count:, bytes: 4_194_304, requests: 20, start: nil, page_size: 100, spool: nil, &deliver)
          raise ArgumentError unless count.is_a?(Integer) && count.between?(1, start ? 100_000 : 1000)
          raise ArgumentError unless requests.is_a?(Integer) && requests.between?(2, 1000)
          raise ArgumentError unless bytes.is_a?(Integer) && bytes.between?(1, 16_777_216)

          verify_suffix(count, bytes, requests, start, page_size, spool, &deliver)
        end

        private

        # Keep offsets, lengths and checksums outside the untrusted file.
        # 40 bytes per block regardless of the Ruby object count.
        class SpoolIndex
          def initialize(start, count)
            @start = start
            @entries = String.new(capacity: count * 40, encoding: Encoding::BINARY)
          end

          def append(index, offset, payload)
            raise Error, 'Unexpected block index' unless index == @start + size

            @entries << [offset, payload.bytesize].pack('N2') << Digest::SHA256.digest(payload)
          end

          def size
            @entries.bytesize / 40
          end

          def each(&block)
            size.times { |i| block.call(entry(i)) }
          end

          def reverse_each(&block)
            (size - 1).downto(0) { |i| block.call(entry(i)) }
          end

          private

          def entry(i)
            [@start + i, *@entries.unpack('N2a32', offset: i * 40)]
          end
        end
        private_constant :SpoolIndex

        def verify_suffix(count, bytes, requests, start, page_size, spool, &deliver)
          proof = IcAgent::Interface.new('ICRC-3').invoke(@agent, @ledger, 'icrc3_get_tip_certificate', read_only: true)
          raise Error, 'Missing tip' unless proof.size == 1

          cert, witness = proof.first.values_at('certificate', 'hash_tree').map { |blob| blob.pack('C*') }
          remaining = bytes - cert.bytesize - witness.bytesize
          raise Error, 'Proof too large' if remaining.negative?

          tip, expected = anchor(cert, witness)
          if start
            length = tip - start + 1
            raise Error, 'Sync window exceeded' unless length.between?(1, count)
            count = length
          end
          raise Error, 'Range before genesis' if count > tip + 1

          blocks = IcAgent::Standards::Blocks.new(@agent, @ledger)
          raise ArgumentError if spool && !deliver
          rows = spool ? SpoolIndex.new(tip - count + 1, count) : []
          blocks.each_block(start: tip - count + 1, length: count, page_size: page_size, max_requests: requests - 1) do |index, block|
            remaining -= value_bytes(block)
            raise Error, 'Block budget exceeded' if remaining.negative?

            if spool
              payload = JSON.generate(pack_blobs(block), max_nesting: 200)
              raise Error, 'Spool budget exceeded' if spool.pos + payload.bytesize > bytes * 8
              rows.append(index, spool.pos, payload)
              raise Error unless spool.write(payload) == payload.bytesize
            else
              rows << [index, block]
            end
          end
          raise Error, 'Truncated range' unless rows.size == count

          hashes = String.new(capacity: 32 * count, encoding: Encoding::BINARY) if deliver
          rows.reverse_each do |row|
            index = row.first
            block = spool ? read_block(spool, row) : row.last
            raise Error, 'Block mismatch' unless index == tip && digest(block) == expected
            hashes << expected if deliver

            parent = pairs(block.fetch('Map')).to_h['phash']
            expected = parent&.fetch('Blob')&.pack('C*')
            raise Error, 'Invalid parent' unless index.zero? ? parent.nil? : expected&.bytesize == 32

            tip -= 1
          end
        rescue IndexError, ::TypeError, ArgumentError, CBOR::MalformedFormatError, EOFError => e
          raise Error.new('Invalid block chain', cause_class: e.class), cause: nil
        else
          return immutable(rows) unless deliver

          offset = hashes.bytesize
          rows.each do |row|
            offset -= 32
            block = spool ? read_block(spool, row) : row.last
            deliver.call(row.first, immutable(block), hashes.byteslice(offset, 32))
          end
          nil
        end

        # Preserve arbitrary precision integers and the original tuple shape.
        # Only encode Blob variants, never map keys or user text.
        def pack_blobs(value)
          case value
          when Hash
            if value.size == 1 && value.key?('Blob')
              bytes = value.fetch('Blob')
              raise Error, 'Invalid Blob' unless bytes.is_a?(Array) && bytes.all? { |b| b.is_a?(Integer) && b.between?(0, 255) }

              { 'Blob' => [bytes.pack('C*')].pack('m0') }
            else
              value.transform_values { |v| pack_blobs(v) }
            end
          when Array then value.map { |v| pack_blobs(v) }
          else value
          end
        end

        def unpack_blobs(value)
          case value
          when Hash
            if value.size == 1 && value.key?('Blob')
              value['Blob'] = value.fetch('Blob').unpack1('m0').bytes
            else
              value.each_value { |v| unpack_blobs(v) }
            end
          when Array then value.each { |v| unpack_blobs(v) }
          end
          value
        end

        def read_block(spool, row)
          _, offset, length, checksum = row
          spool.seek(offset)
          payload = spool.read(length)
          raise Error, 'Corrupted block spool' unless payload && Digest::SHA256.digest(payload) == checksum

          unpack_blobs(JSON.parse(payload, max_nesting: 200))
        end

        def immutable(value)
          case value
          when Array then value.each { |item| immutable(item) }
          when Hash then value.each { |k, v| immutable(k); immutable(v) }
          end
          value.freeze
        end

        def anchor(cert, witness)
          tree = IcAgent::CBOR.decode(witness, max_items: 4096)
          tree = tree.value if tree.is_a?(IcAgent::CBOR::Tagged) && tree.tag == 55_799
          Witness.validate(tree, 0)
          labels = IcAgent::Certificate.flatten_forks(tree).filter_map do |node|
            next if node.first == 4
            raise Error, 'Invalid tip labels' unless node.first == 2

            node[1]
          end
          raise Error, 'Ambiguous tip labels' unless labels.each_cons(2).all? { |a, b| a < b }
          certificate = IcAgent::Certification.decode(cert, max_items: 16_384)
          root = IcAgent::Certificate.reconstruct(tree)
          @verifier.certified_data!(certificate, @ledger, root)
          wrapper = IcAgent::CBOR::Tagged.new(55_799, { 'tree' => tree })
          raw, hash = %w[last_block_index last_block_hash].map do |key|
            status, value = IcAgent::Certificate.lookup_result([key], wrapper)
            raise Error, 'Missing witness' unless status == :found

            value
          end
          raise Error, 'Invalid tip' unless hash.bytesize == 32 && raw.bytesize.between?(1, 10)

          raise Error, 'Truncated tip' if raw.getbyte(-1) >= 128

          index = LEB128.decode_unsigned(StringIO.new(raw))
          raise Error, 'Noncanonical tip' unless LEB128.encode_unsigned(index).string.b == raw

          [index, hash]
        end

        def pairs(entries)
          list = entries.map { |item| item.is_a?(Array) ? item : [item.fetch('_0_'), item.fetch('_1_')] }
          raise Error, 'Duplicate key' unless list.to_h.size == list.size

          list
        end

        # Count the Candid Value payload, including variant indices and lengths.
        # Nat and Int can be wider than the SDK's CBOR integer representation.
        def value_bytes(node, depth = 0)
          raise Error, 'Invalid value' unless depth <= 48 && node.is_a?(Hash) && node.size == 1

          kind, value = node.first
          size = case kind
                 when 'Nat' then LEB128.encode_unsigned(value).string.bytesize
                 when 'Int' then LEB128.encode_signed(value).string.bytesize
                 when 'Text' then sized(value.bytesize)
                 when 'Blob' then sized(value.size)
                 when 'Array'
                   LEB128.encode_unsigned(value.size).string.bytesize + value.sum { |item| value_bytes(item, depth + 1) }
                 when 'Map'
                   LEB128.encode_unsigned(value.size).string.bytesize +
                     pairs(value).sum { |k, v| sized(k.bytesize) + value_bytes(v, depth + 1) }
                 else raise Error, 'Invalid variant'
                 end
          1 + size
        end

        def sized(length)
          LEB128.encode_unsigned(length).string.bytesize + length
        end

        public

        def digest(node, depth = 0)
          raise Error, 'Invalid value' unless depth <= 48 && node.is_a?(Hash) && node.size == 1

          kind, value = node.first
          payload = case kind
                    when 'Blob' then value.pack('C*')
                    when 'Text' then value.b
                    when 'Nat' then LEB128.encode_unsigned(value).string
                    when 'Int' then LEB128.encode_signed(value).string
                    when 'Array' then value.map { |item| digest(item, depth + 1) }.join
                    when 'Map'
                      pairs(value).map { |k, v| Digest::SHA256.digest(k.b) + digest(v, depth + 1) }.sort.join
                    else raise Error, 'Invalid variant'
                    end
          Digest::SHA256.digest(payload)
        end
      end
      private_constant :ChainReplay, :BudgetReader
    end
  end
end
