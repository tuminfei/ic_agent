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
        LEB128.encode_signed(TypeIds::Null).string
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
        LEB128.encode_signed(TypeIds::Empty).string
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
        LEB128.encode_signed(val ? 1 : 0).string
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Bool).string
      end

      def decode_value(b, t)
        check_type(t)
        byte = IcAgent::Candid.safe_read_byte(b)
        case byte
        when '01' then true
        when '00' then false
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
        LEB128.encode_signed(TypeIds::Reserved).string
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

        LEB128.encode_unsigned(buf.bytesize).string + buf.b
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Text).string
      end

      def decode_value(b, t)
        check_type(t)
        length = IcAgent::Candid.leb128u_decode(b).to_i
        buf = IcAgent::Candid.safe_read(b, length)
        text = [buf].pack('H*').force_encoding(Encoding::UTF_8)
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
        LEB128.encode_signed(val).string
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Int).string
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
        LEB128.encode_unsigned(val).string
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Nat).string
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
      def initialize(bits)
        super()
        @bits = bits
        raise ArgumentError, 'not a valid float type' unless [32, 64].include?(@bits)
      end

      def covariant(x)
        x.is_a?(Float)
      end

      def encode_value(val)
        if @bits == 32
          [val].pack('e')
        elsif @bits == 64
          [val].pack('E')
        else
          raise ValueError, 'The length of float have to be 32 bits or 64 bits '
        end
      end

      def encode_type(_type_table = nil)
        opcode = if @bits == 32
                   TypeIds::Float32
                 else
                   TypeIds::Float64
                 end
        LEB128.encode_signed(opcode).string
      end

      def decode_value(b, t)
        check_type(t)
        by = IcAgent::Candid.safe_read(b, @bits / 8)
        if @bits == 32
          [by].pack('H*').unpack('e')[0]
        elsif @bits == 64
          [by].pack('H*').unpack('E')[0]
        else
          raise ValueError, 'The length of float have to be 32 bits or 64 bits '
        end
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
        case @bits
        when 8
          buf = [val].pack('c') # signed char -> Int8
        when 16
          buf = [val].pack('s<') # short -> Int16
        when 32
          buf = [val].pack('l<') # int -> Int32
        when 64
          buf = [val].pack('q<') # long long -> Int64
        else
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
        buf
      end

      def encode_type(_type_table = nil)
        offset = (Math.log2(@bits) - 3).to_i
        LEB128.encode_signed(-9 - offset).string
      end

      def decode_value(b, t)
        check_type(t)
        by = IcAgent::Candid.safe_read(b, @bits / 8)
        case @bits
        when 8
          [by].pack('H*').unpack('c')[0] # signed char -> Int8
        when 16
          [by].pack('H*').unpack('s<')[0] # short -> Int16
        when 32
          [by].pack('H*').unpack('l<')[0] # int -> Int32
        when 64
          [by].pack('H*').unpack('q<')[0] # long long -> Int64
        else
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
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
        case @bits
        when 8
          buf = [val].pack('C') # unsigned char -> Nat8
        when 16
          buf = [val].pack('S<') # unsigned short -> Nat16
        when 32
          buf = [val].pack('L<') # unsigned int -> Nat32
        when 64
          buf = [val].pack('Q<') # unsigned long long -> Nat64
        else
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
        buf
      end

      def encode_type(_type_table = nil)
        offset = Math.log2(@bits).to_i - 3
        LEB128.encode_signed(-5 - offset).string
      end

      def decode_value(b, t)
        check_type(t)
        by = IcAgent::Candid.safe_read(b, @bits / 8)
        case @bits
        when 8
          return [by].pack('H*').unpack('C').first # unsigned char -> Nat8
        when 16
          return [by].pack('H*').unpack('S<').first # unsigned short -> Nat16
        when 32
          return [by].pack('H*').unpack('L<').first # unsigned int -> Nat32
        when 64
          return [by].pack('H*').unpack('Q<').first # unsigned long long -> Nat64
        else
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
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
        l = LEB128.encode_unsigned(buf.size).string
        tag + l + buf
      end

      def encode_type(_type_table = nil)
        LEB128.encode_signed(TypeIds::Principal).string
      end

      def decode_value(b, t)
        check_type(t)
        res = IcAgent::Candid.safe_read_byte(b)
        if res != '01'
          raise ValueError, 'Cannot decode principal'
        end

        length = IcAgent::Candid.leb128u_decode(b)
        IcAgent::Principal.from_hex(IcAgent::Candid.safe_read(b, length)).to_str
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
