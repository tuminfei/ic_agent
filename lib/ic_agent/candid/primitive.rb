module IcAgent
  class Candid
    # Represents an IDL type.
    class BaseType
      def display
        return self.name
      end

      def build_type_table(type_table)
        unless type_table.has(self)
          self._build_type_table_impl(type_table)
        end
      end

      def self.covariant
        raise NotImplementedError, 'subclass must implement abstract method'
      end

      def self.decode_value
        raise NotImplementedError, 'subclass must implement abstract method'
      end

      def self.encode_type
        raise NotImplementedError, 'subclass must implement abstract method'
      end

      def self.encode_value
        raise NotImplementedError, 'subclass must implement abstract method'
      end

      def self.check_type
        raise NotImplementedError, 'subclass must implement abstract method'
      end

      def self._build_type_table_impl(type_table = nil)
        raise NotImplementedError, 'subclass must implement abstract method'
      end
    end

    class PrimitiveType < BaseType
      def check_type(t)
        if self.name != t.name
          raise ValueError, "type mismatch: type on the wire #{t.name}, expect type #{self.name}"
        end

        t
      end

      def _build_type_table_impl(_type_table = nil)
        # No type table encoding for Primitive types.
        return
      end
    end

    class ConstructType < BaseType
      def check_type(t)
        if t.is_a?(RecClass)
          ty = t.get_type()
          if ty == nil
            raise ValueError, 'type mismatch with uninitialized type'
          end

          return ty
        else
          raise ValueError, "type mismatch: type on the wire #{t.name}, expect type #{self.name}"
        end
      end

      def encode_type(type_table)
        return type_table.index_of(self.name)
      end
    end

    # Represents an IDL Null
    # check None == Null ?
    class NullClass < PrimitiveType
      def covariant(x)
        x == nil
      end

      def encode_value(_val)
        ''
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Null).string.b
      end

      def decode_value(_b, t)
        check_type(t)
        return nil
      end

      def name
        'null'
      end

      def id
        TypeIds::Null
      end
    end

    # Represents an IDL Empty, a type which has no inhabitants.
    class EmptyClass < PrimitiveType
      def covariant(_x)
        false
      end

      def encode_value(_val)
        raise ValueError, 'Empty cannot appear as a function argument'
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Empty).string.b
      end

      def decode_value(_b, _t)
        raise ValueError, 'Empty cannot appear as an output'
      end

      def name
        'empty'
      end

      def id
        TypeIds::Empty
      end
    end

    # Represents an IDL Bool
    class BoolClass < PrimitiveType
      def covariant(x)
        x.is_a?(TrueClass) || x.is_a?(FalseClass)
      end

      def encode_value(val)
        LEB128.encode_signed(val ? 1 : 0).string.b
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Bool).string.b
      end

      def decode_value(b, t)
        check_type(t)
        byte = b.byte
        case byte
        when 1 then true
        when 0 then false
        else
          raise ValueError, 'Boolean value out of range'
        end
      end

      def name
        'bool'
      end

      def id
        TypeIds::Bool
      end
    end

    # Represents an IDL Reserved
    class ReservedClass < PrimitiveType
      def covariant(_x)
        true
      end

      def encode_value(_value = nil)
        ''
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Reserved).string.b
      end

      def decode_value(b, t)
        if name != t.name
          t.decode_value(b, t)
        end
        nil
      end

      def name
        'reserved'
      end

      def id
        TypeIds::Reserved
      end
    end

    # Represents an IDL Text
    class TextClass < PrimitiveType
      def covariant(x)
        x.is_a?(String)
      end

      def encode_value(val)
        buf = val.encode(Encoding::UTF_8)
        raise ValueError, 'Invalid UTF-8 text' unless buf.valid_encoding?

        LEB128.encode_unsigned(buf.bytesize).string.b + buf.b
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Text).string.b
      end

      def decode_value(b, t)
        check_type(t)
        length = IcAgent::Candid.leb128u_decode(b).to_i
        buf = b.read_bytes(length)
        text = buf.force_encoding(Encoding::UTF_8)
        raise ValueError, 'Invalid UTF-8 text' unless text.valid_encoding?

        text
      end

      def name
        'text'
      end

      def id
        TypeIds::Text
      end
    end

    # Represents an IDL Int
    class IntClass < PrimitiveType
      def covariant(x)
        x.is_a?(Integer)
      end

      def encode_value(val)
        LEB128.encode_signed(val).string.b
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Int).string.b
      end

      def decode_value(b, t)
        check_type(t)
        IcAgent::Candid.leb128i_decode(b)
      end

      def name
        'int'
      end

      def id
        TypeIds::Int
      end
    end

    # Represents an IDL Nat
    class NatClass < PrimitiveType
      def covariant(x)
        x.is_a?(Integer) && x >= 0
      end

      def encode_value(val)
        LEB128.encode_unsigned(val).string.b
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Nat).string.b
      end

      def decode_value(pipe, t)
        check_type(t)
        IcAgent::Candid.leb128u_decode(pipe)
      end

      def name
        'nat'
      end

      def id
        TypeIds::Nat
      end
    end

    # Represents an IDL Float
    class FloatClass < PrimitiveType
      FORMATS = { 32 => 'e', 64 => 'E' }.freeze

      def initialize(bits)
        super()
        @bits = bits
        raise ArgumentError, 'not a valid float type' unless [32, 64].include?(@bits)
      end

      def covariant(x)
        x.is_a?(Float)
      end

      def encode_value(val)
        [val].pack(FORMATS.fetch(@bits))
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(id).string.b
      end

      def decode_value(b, t)
        check_type(t)
        b.read_bytes(@bits / 8).unpack1(FORMATS.fetch(@bits))
      end

      def name
        "float#{@bits}"
      end

      def id
        if @bits == 32
          TypeIds::Float32
        else
          TypeIds::Float64
        end
      end
    end

    # Represents an IDL fixed-width Int(n)
    class FixedIntClass < PrimitiveType
      FORMATS = { 8 => 'c', 16 => 's<', 32 => 'l<', 64 => 'q<' }.freeze

      def initialize(bits)
        super()
        @bits = bits
        unless [8, 16, 32, 64].include?(@bits)
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
      end

      def covariant(x)
        min_val = -1 * 2**(@bits - 1)
        max_val = -1 + 2**(@bits - 1)
        if x.is_a?(Integer) && x >= min_val && x <= max_val
          true
        else
          false
        end
      end

      def encode_value(val)
        [val].pack(FORMATS.fetch(@bits))
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(id).string.b
      end

      def decode_value(b, t)
        check_type(t)
        b.read_bytes(@bits / 8).unpack1(FORMATS.fetch(@bits))
      end

      def name
        "int#{@bits}"
      end

      def id
        case @bits
        when 8
          TypeIds::Int8
        when 16
          TypeIds::Int16
        when 32
          TypeIds::Int32
        when 64
          TypeIds::Int64
        end
      end
    end

    # Represents an IDL fixed-width Nat(n)
    class FixedNatClass < PrimitiveType
      FORMATS = { 8 => 'C', 16 => 'S<', 32 => 'L<', 64 => 'Q<' }.freeze

      def initialize(bits)
        super()
        @bits = bits
        unless [8, 16, 32, 64].include? bits
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
      end

      def covariant(x)
        max_val = -1 + 2**@bits
        x.is_a?(Integer) && x >= 0 && x <= max_val
      end

      def encode_value(val)
        [val].pack(FORMATS.fetch(@bits))
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(id).string.b
      end

      def decode_value(b, t)
        check_type(t)
        b.read_bytes(@bits / 8).unpack1(FORMATS.fetch(@bits))
      end

      def name
        "nat#{@bits}"
      end

      def id
        case @bits
        when 8
          TypeIds::Nat8
        when 16
          TypeIds::Nat16
        when 32
          TypeIds::Nat32
        when 64
          TypeIds::Nat64
        end
      end
    end

    # Represents an IDL principal reference
    class PrincipalClass < PrimitiveType
      def self.pack_bytes(bytes)
        unless bytes.is_a?(Array) && bytes.size <= 29 && bytes.all? { |byte| byte.is_a?(Integer) && byte.between?(0, 255) }
          raise ValueError, 'Invalid principal byte array'
        end

        bytes.pack('C*')
      end

      def covariant(x)
        if x.is_a?(String)
          p = IcAgent::Principal.from_str(x)
        elsif x.is_a?(Array)
          p = IcAgent::Principal.from_hex(PrincipalClass.pack_bytes(x).unpack1('H*'))
        else
          raise ValueError, 'only support string or bytes format'
        end
        p.is_a?(IcAgent::Principal)
      end

      def encode_value(val)
        tag = 1.chr(Encoding::ASCII_8BIT)
        if val.is_a?(String)
          buf = IcAgent::Principal.from_str(val).bytes
        elsif val.is_a?(Array)
          buf = PrincipalClass.pack_bytes(val)
        else
          raise ValueError, 'Principal should be string or bytes.'
        end
        l = LEB128.encode_unsigned(buf.size).string.b
        tag + l + buf
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Principal).string.b
      end

      def decode_value(b, t)
        check_type(t)
        res = b.byte
        if res != 1
          raise ValueError, 'Cannot decode principal'
        end

        length = IcAgent::Candid.leb128u_decode(b)
        IcAgent::Principal.new(bytes: b.read_bytes(length)).to_str
      end

      def name
        'principal'
      end

      def id
        TypeIds::Principal
      end
    end
  end
end
