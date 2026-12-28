module IcAgent
  class Candid
    class RecClass < ConstructType
      def initialize
        super()
        @id = object_id
        @type = nil
      end

      def fill(t)
        raise ValueError, 'Invalid recursive type' unless t.is_a?(BaseType) && !t.is_a?(RecClass)
        raise ValueError, 'Recursive type already bound' if @type

        @type = t
      end

      def get_type
        if @type.is_a?(RecClass)
          @type.get_type
        else
          @type
        end
      end

      def covariant(x)
        return false if @type.nil?

        @type.covariant(x)
      end

      def encode_value(val)
        if @type.nil?
          raise ValueError, 'Recursive type uninitialized'
        else
          @type.encode_value(val)
        end
      end

      def encode_type(type_table)
        if @type.is_a?(PrimitiveType)
          @type.encode_type(type_table)
        else
          super(type_table)
        end
      end

      def _build_type_table_impl(type_table)
        if @type.nil?
          raise ValueError, 'Recursive type uninitialized'
        else
          if !get_type.is_a?(PrimitiveType)
            type_table.add(self, '')
            @type.build_type_table(type_table)
            type_table.merge(self, @type.name)
          end
        end
      end

      def decode_value(b, t)
        if @type.nil?
          raise ValueError, 'Recursive type uninitialized'
        else
          b.nested { @type.decode_value(b, t) }
        end
      end

      def name
        "rec_#{@id}"
      end

      def display
        if @type.nil?
          raise ValueError, 'Recursive type uninitialized'
        else
          "#{name}.#{@type.name}"
        end
      end
    end
  end
end
