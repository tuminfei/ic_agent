module IcAgent
  class Candid
    class Pipe
      def initialize(buffer = '', _length = 0)
        @depth = 0
        @items = 0
        @buffer = buffer
        @view = buffer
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

      def buffer
        @view
      end

      def length
        @view.bytesize / 2
      end

      def end?
        length == 0
      end

      def read(num)
        if num.negative? || length < num
          raise ValueError, 'Wrong: out of bound'
        end

        read_num = num * 2
        res = @view[0...read_num]
        @view = @view[read_num...@view.length]
        return res
      end

      def readbyte
        res = @view[0, 2]
        @view = @view[2...@view.length]
        return res
      end
    end
  end
end
