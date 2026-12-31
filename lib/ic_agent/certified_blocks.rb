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
        rows = certified_blocks(count: count, bytes: bytes, requests: requests)
        hash = ->(value) { ChainReplay.block_hash(value).unpack1('H*') }
        if position
          index = position.fetch('index')
          offset = rows.index { |i, _| i == index }
          unless offset && position.fetch('ledger') == @id && hash.call(rows[offset].last) == position.fetch('hash')
            raise VerificationError, 'Checkpoint not present in certified suffix'
          end
        end
        last, block = rows.last
        checkpoint = { 'ledger' => @id.dup.freeze, 'index' => last, 'hash' => hash.call(block).freeze }.freeze
        [position ? rows.drop(offset + 1).freeze : rows, checkpoint]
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

        def replay(count:, bytes: 4_194_304, requests: 20)
          raise ArgumentError unless count.is_a?(Integer) && count.between?(1, 1000)
          raise ArgumentError unless requests.is_a?(Integer) && requests.between?(2, 1000)
          raise ArgumentError unless bytes.is_a?(Integer) && bytes.between?(1, 16_777_216)

          verify_suffix(count, bytes, requests)
        end

        private

        def verify_suffix(count, bytes, requests)
          proof = IcAgent::Interface.new('ICRC-3').invoke(@agent, @ledger, 'icrc3_get_tip_certificate', read_only: true)
          raise Error, 'Missing tip' unless proof.size == 1

          cert, witness = proof.first.values_at('certificate', 'hash_tree').map { |blob| blob.pack('C*') }
          remaining = bytes - cert.bytesize - witness.bytesize
          raise Error, 'Proof too large' if remaining.negative?

          tip, expected = anchor(cert, witness)
          raise Error, 'Range before genesis' if count > tip + 1

          blocks = IcAgent::Standards::Blocks.new(@agent, @ledger)
          rows = []
          blocks.each_block(start: tip - count + 1, length: count, max_requests: requests - 1) do |index, block|
            remaining -= value_bytes(block)
            raise Error, 'Block budget exceeded' if remaining.negative?

            rows << [index, block]
          end
          raise Error, 'Truncated range' unless rows.size == count

          rows.reverse_each do |index, block|
            raise Error, 'Block mismatch' unless index == tip && digest(block) == expected

            parent = pairs(block.fetch('Map')).to_h['phash']
            expected = parent&.fetch('Blob')&.pack('C*')
            raise Error, 'Invalid parent' unless index.zero? ? parent.nil? : expected&.bytesize == 32

            tip -= 1
          end
          immutable(rows)
        rescue IndexError, ::TypeError, ArgumentError, CBOR::MalformedFormatError, EOFError => e
          raise VerificationError.new('Invalid ICRC-3 evidence', cause_class: e.class), cause: nil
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
          validate(tree, 0)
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

        def validate(tree, depth)
          raise Error, 'Tree too deep' if depth > 48

          case tree
          in [0] then nil
          in [1, left, right]
            validate(left, depth + 1)
            validate(right, depth + 1)
          in [2, String => label, child] if label.encoding == Encoding::BINARY
            validate(child, depth + 1)
          in [3, String => bytes] if bytes.encoding == Encoding::BINARY then nil
          in [4, String => bytes] if bytes.encoding == Encoding::BINARY && bytes.bytesize == 32 then nil
          else raise Error, 'Malformed tree'
          end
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
