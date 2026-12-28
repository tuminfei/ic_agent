module IcAgent
  class Candid
    class TypeTable
      attr_accessor :typs, :idx

      def initialize
        @typs = []
        @idx = {}
      end

      def has(obj)
        return @idx.has_key?(obj.name)
      end

      def add(obj, buf)
        idx = @typs.length
        @idx[obj.name] = idx
        @typs.append(buf.b)
      end

      def merge(obj, knot)
        idx = self.has(obj) ? @idx[obj.name] : nil
        knot_idx = @idx.has_key?(knot) ? @idx[knot] : nil

        raise ValueError, "Missing type index for #{obj.name}" if idx == nil
        raise ValueError, "Missing type index for #{knot}" if knot_idx == nil

        @typs[idx] = @typs[knot_idx]
        # delete the type
        @typs.delete_at(knot_idx)
        @idx.delete(knot)
      end

      def encode
        l = 0
        @typs.each do |t|
          if t.length != 0
            l += 1
          end
        end

        length = LEB128.encode_unsigned(l).string.b
        buf = @typs.join('')
        return "#{length}#{buf}"
      end

      def index_of(type_name)
        raise ValueError, "Missing type index for #{type_name}" if !@idx.has_key?(type_name)

        return LEB128.encode_signed(@idx[type_name] | 0).string.b
      end
    end
  end
end
