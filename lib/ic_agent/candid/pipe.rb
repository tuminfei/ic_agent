module IcAgent
  class Candid
    class Pipe
      def initialize(buffer = '', _length = 0, binary: false)
        @depth = 0
        @items = 0
        @bytes = binary ? buffer : [buffer].pack('H*')
        @offset = 0
      end

      def nested
        @depth += 1
        raise ValueError, 'Candid nesting limit' if @depth > 128

        yield
      ensure
        @depth -= 1
      end

      def count!(size)
        @items += size
        raise ValueError, 'Candid collection limit' if @items > 1_000_000
      end

      # Hex-facing helpers remain available to legacy codec callers.
      def buffer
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

        read_bytes(num).unpack1('H*')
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
