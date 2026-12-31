module IcAgent
  class Candid
    class Pipe
      def initialize(buffer = '', _length = 0, binary: false, blob_limit: 16 * 1024 * 1024)
        unless blob_limit.is_a?(Integer) && blob_limit.between?(0, 16 * 1024 * 1024)
          raise ArgumentError, 'Invalid Candid blob limit'
        end

        @blob_remaining = blob_limit
        @depth = 0
        @items = 0
        if binary
          @bytes = buffer
        else
          @hex = buffer
          @bytes = [buffer.byteslice(0, buffer.bytesize / 2 * 2)].pack('H*')
        end
        @offset = 0
      end

      # Scope field maps to one decode. Never retain caller schemas globally.
      def field_table(type)
        @field_tables ||= {}.compare_by_identity
        @field_tables[type] ||= type.fields.each_key.to_h { |key| [type.field_id(key), key] }.freeze
      end

      def variant_keys(type)
        @variant_keys ||= {}.compare_by_identity
        @variant_keys[type] ||= type.fields.keys.freeze
      end

      def read_blob(size)
        raise ValueError, 'Candid blob limit' if size > @blob_remaining

        @blob_remaining -= size
        read_bytes(size)
      end

      def nested
        @depth += 1
        raise ValueError, 'Candid nesting limit' if @depth > 128

        yield
      ensure
        @depth -= 1
      end

      def item_count
        @items
      end

      def count!(size)
        @items += size
        raise ValueError, 'Candid collection limit' if @items > 1_000_000
      end

      # Hex-facing helpers remain available to legacy codec callers.
      def buffer
        return @hex.byteslice(@offset * 2..) if @hex

        @bytes.byteslice(@offset, length).unpack1('H*')
      end

      def length
        @bytes.bytesize - @offset
      end

      def end?
        length.zero?
      end

      def read(num)
        raise ValueError, 'Wrong: out of bound' if num.negative? || length < num

        return read_bytes(num).unpack1('H*') unless @hex

        result = @hex.byteslice(@offset * 2, num * 2)
        @offset += num
        result
      end

      def readbyte
        read(1)
      end

      def read_bytes(size)
        raise ArgumentError, 'unexpected end of buffer' if size.negative? || size > length

        bytes = @bytes.byteslice(@offset, size)
        @offset += size
        bytes.force_encoding(Encoding::BINARY)
      end

      def byte
        raise ArgumentError, 'unexpected end of buffer' if end?

        value = @bytes.getbyte(@offset)
        @offset += 1
        value
      end
    end
  end
end
