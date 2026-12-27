require_relative 'errors'
require_relative 'principal'
require_relative 'utils'
require 'openssl'
require 'leb128'
require 'securerandom'
require 'digest'
require 'stringio'
require 'ruby_enum'

module IcAgent
  class Candid
    class TypeIds
      include Ruby::Enum
      include IcAgent::Utils

      define :Null, -1
      define :Bool, -2
      define :Nat, -3
      define :Int, -4
      define :Nat8, -5
      define :Nat16, -6
      define :Nat32, -7
      define :Nat64, -8
      define :Int8, -9
      define :Int16, -10
      define :Int32, -11
      define :Int64, -12
      define :Float32, -13
      define :Float64, -14
      define :Text, -15
      define :Reserved, -16
      define :Empty, -17
      define :Opt, -18
      define :Vec, -19
      define :Record, -20
      define :Variant, -21
      define :Func, -22
      define :Service, -23
      define :Principal, -24
    end

    PREFIX = 'DIDL'
    SINGLE_TYPES = %w[null bool nat int nat8 nat16 nat32 nat64 int8 int16 int32 int64 float32 float64 text reserved empty principal]
    MULTI_TYPES = %w[opt vec record variant func service blob]
    RESULT_TYPE = %w[Ok Err]

    ALL_TYPES = SINGLE_TYPES + MULTI_TYPES

    require_relative 'candid/type_table'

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
      def initialize
        super
      end

      def check_type(t)
        if self.name != t.name
          raise ValueError, "type mismatch: type on the wire #{t.name}, expect type #{self.name}"
        end

        t
      end

      def _build_type_table_impl(type_table = nil)
        # No type table encoding for Primitive types.
        return
      end
    end

    class ConstructType < BaseType
      def initialize
        super
      end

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
      def initialize()
        super
      end

      def covariant(x)
        x == nil
      end

      def encode_value(val)
        ''
      end

      def encode_type(type_table = nil)
        LEB128.encode_signed(TypeIds::Null).string
      end

      def decode_value(b, t)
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
      def initialize
        super
      end

      def covariant(x)
        false
      end

      def encode_value(val)
        raise ValueError, 'Empty cannot appear as a function argument'
      end

      def encode_type(type_table = nil)
        LEB128.encode_signed(TypeIds::Empty).string
      end

      def decode_value(b, t)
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
      def initialize
        super
      end

      def covariant(x)
        x.is_a?(TrueClass) || x.is_a?(FalseClass)
      end

      def encode_value(val)
        LEB128.encode_signed(val ? 1 : 0).string
      end

      def encode_type(type_table = nil)
        LEB128.encode_signed(TypeIds::Bool).string
      end

      def decode_value(b, t)
        check_type(t)
        byte = IcAgent::Candid.safe_read_byte(b)
        str_io = StringIO.new
        str_io.putc(byte.hex)
        if LEB128.decode_signed(str_io) == 1
          true
        elsif LEB128.decode_signed(str_io) == 0
          false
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
      def initialize
        super
      end

      def covariant(x)
        true
      end

      def encode_value
        ''
      end

      def encode_type(type_table = nil)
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
      def initialize
        super
      end

      def covariant(x)
        x.is_a?(String)
      end

      def encode_value(val)
        buf = val.encode(Encoding::UTF_8)
        raise ValueError, 'Invalid UTF-8 text' unless buf.valid_encoding?

        LEB128.encode_unsigned(buf.bytesize).string + buf.b
      end

      def encode_type(type_table = nil)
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
      def initialize
        super
      end

      def covariant(x)
        x.is_a?(Integer)
      end

      def encode_value(val)
        LEB128.encode_signed(val).string
      end

      def encode_type(type_table = nil)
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
      def initialize
        super
      end

      def covariant(x)
        x.is_a?(Integer) && x >= 0
      end

      def encode_value(val)
        LEB128.encode_unsigned(val).string
      end

      def encode_type(type_table = nil)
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
          [val].pack('f')
        elsif @bits == 64
          [val].pack('d')
        else
          raise ValueError, 'The length of float have to be 32 bits or 64 bits '
        end
      end

      def encode_type(type_table = nil)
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
          [by].pack('H*').unpack('f')[0]
        elsif @bits == 64
          [by].pack('H*').unpack('d')[0]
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
        if x >= min_val && x <= max_val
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
          buf = [val].pack('s') # short -> Int16
        when 32
          buf = [val].pack('l') # int -> Int32
        when 64
          buf = [val].pack('q') # long long -> Int64
        else
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
        buf
      end

      def encode_type(type_table = nil)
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
          [by].pack('H*').unpack('s')[0] # short -> Int16
        when 32
          [by].pack('H*').unpack('l')[0] # int -> Int32
        when 64
          [by].pack('H*').unpack('q')[0] # long long -> Int64
        else
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
      end

      def name
        "int#{@bits.to_s}"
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
        x >= 0 && x <= max_val
      end

      def encode_value(val)
        case @bits
        when 8
          buf = [val].pack('C') # unsigned char -> Nat8
        when 16
          buf = [val].pack('S') # unsigned short -> Nat16
        when 32
          buf = [val].pack('L') # unsigned int -> Nat32
        when 64
          buf = [val].pack('Q') # unsigned long long -> Nat64
        else
          raise ArgumentError, 'bits only support 8, 16, 32, 64'
        end
        buf
      end

      def encode_type(type_table = nil)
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
          return [by].pack('H*').unpack('S').first # unsigned short -> Nat16
        when 32
          return [by].pack('H*').unpack('L').first # unsigned int -> Nat32
        when 64
          return [by].pack('H*').unpack('Q').first # unsigned long long -> Nat64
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
      def initialize
        super
      end

      def covariant(x)
        if x.is_a?(String)
          p = IcAgent::Principal.from_str(x)
        elsif x.is_a?(Array)
          p = IcAgent::Principal.from_hex(x.pack('C*').unpack1('H*'))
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
          buf = val.pack('C*')
        else
          raise ValueError, 'Principal should be string or bytes.'
        end
        l = LEB128.encode_unsigned(buf.size).string
        tag + l + buf
      end

      def encode_type(type_table = nil)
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

    # Represents an IDL Array
    class VecClass < ConstructType
      def initialize(_type)
        super()
        @interior_type = _type
      end

      def covariant(x)
        x.is_a?(Enumerable) && !x.any? { |item| !@interior_type.covariant(item) }
      end

      def encode_value(val)
        length = LEB128.encode_unsigned(val.length).string
        vec = val.map { |v| @interior_type.encode_value(v) }
        (length + vec.join).b
      end

      def _build_type_table_impl(type_table)
        @interior_type.build_type_table(type_table)
        op_code = LEB128.encode_signed(TypeIds::Vec).string
        buffer = @interior_type.encode_type(type_table)
        type_table.add(self, op_code + buffer)
      end

      def decode_value(b, t)
        vec = check_type(t)
        raise 'Not a vector type' unless vec.is_a?(VecClass)

        length = IcAgent::Candid.leb128u_decode(b)
        b.count!(length)
        rets = []
        wire_type = vec.instance_variable_get(:@interior_type)
        length.times { rets << @interior_type.decode_value(b, wire_type) }
        rets
      end

      def name
        "vec (#{@interior_type.name})"
      end

      def id
        TypeIds::Vec
      end

      def display
        "vec #{@interior_type.display}"
      end
    end

    # Represents an IDL Option
    class OptClass < ConstructType
      def initialize(_type)
        super()
        @type = _type
      end

      def covariant(x)
        x.is_a?(Array) && (x.empty? || (x.length == 1 && @type.covariant(x[0])))
      end

      def encode_value(val)
        if val.empty?
          "\x00".b
        else
          "\x01".b + @type.encode_value(val[0])
        end
      end

      def _build_type_table_impl(type_table)
        @type.build_type_table(type_table)
        op_code = LEB128.encode_signed(TypeIds::Opt).string
        buffer = @type.encode_type(type_table)
        type_table.add(self, op_code + buffer)
      end

      def decode_value(b, t)
        opt = check_type(t)
        raise ValueError, 'Not an option type' unless opt.is_a?(OptClass)

        flag = IcAgent::Candid.safe_read_byte(b)
        if flag == '00'
          []
        elsif flag == '01'
          [@type.decode_value(b, opt.instance_variable_get(:@type))]
        else
          raise ValueError, 'Not an option value'
        end
      end

      def name
        "opt (#{@type.name})"
      end

      def id
        TypeIds::Opt
      end

      def display
        "opt (#{@type.display})"
      end
    end

    # Represents an IDL Record
    class RecordClass < ConstructType
      attr_reader :fields

      def initialize(field)
        super()
        labels = field.keys.map { |key| Utils.label_hash(key) }
        raise ValueError, 'Duplicate field ID' unless labels.uniq.size == labels.size

        @fields = field.sort_by { |k, _v| IcAgent::Utils.label_hash(k) }.to_h
      end

      def try_as_tuple
        res = []
        idx = 0
        @fields.each do |k, v|
          return nil unless k == "_#{idx}_" # check

          res << v
          idx += 1
        end
        res
      end

      def covariant(x)
        raise ArgumentError, 'Expected dict type input.' unless x.is_a?(Hash)

        @fields.each do |k, v|
          raise ArgumentError, "Record is missing key #{k}" unless x.key?(k)
          return false unless v.covariant(x[k])
        end

        true
      end

      def encode_value(val)
        bufs = @fields.map { |k, v| v.encode_value(val[k]) }
        bufs.join.b
      end

      def _build_type_table_impl(type_table)
        @fields.values.each do |field_value|
          field_value.send(:build_type_table, type_table)
        end

        op_code = LEB128.encode_signed(TypeIds::Record).string
        length = LEB128.encode_unsigned(@fields.size).string

        fields = @fields.map { |k, v|
          LEB128.encode_unsigned(IcAgent::Utils.label_hash(k)).string + v.encode_type(type_table)
        }.join.b
        type_table.add(self, op_code + length + fields)
      end

      def decode_value(b, t)
        record = check_type(t)
        raise ArgumentError, 'Not a record type' unless record.is_a?(RecordClass)

        expected = @fields.keys.to_h { |name| [Utils.label_hash(name), name] }
        result = {}
        record.fields.each do |wire_key, wire_type|
          key = expected.delete(Utils.label_hash(wire_key))
          if key
            result[key] = @fields.fetch(key).decode_value(b, wire_type)
          else
            wire_type.decode_value(b, wire_type)
          end
        end
        expected.each_value do |key|
          raise ValueError, 'Missing required record field' unless @fields[key].is_a?(OptClass)

          result[key] = []
        end
        result
      end

      def name
        fields = @fields.map { |k, v| "#{k}:#{v.name}" }.join(';')
        "record {#{fields}}"
      end

      def id
        TypeIds::Record
      end

      def display
        d = {}
        @fields.each { |k, v| d[v] = v.display }
        "record #{d}"
      end
    end

    # Represents Tuple, a syntactic sugar for Record.
    class TupleClass < RecordClass
      attr_accessor :components

      def initialize(*_components)
        x = {}
        _components.each_with_index do |v, i|
          x["_#{i}_"] = v
        end
        super(x)
        @components = _components
      end

      def covariant(x)
        unless x.is_a?(Array)
          raise ValueError, 'Expected tuple type input.'
        end

        @components.each_with_index do |v, idx|
          unless v.covariant(x[idx])
            return false
          end
        end
        x.length >= @fields.length
      end

      def encode_value(val)
        bufs = ''.b
        @components.each_with_index do |_, i|
          bufs += @components[i].encode_value(val[i])
        end
        bufs
      end

      def decode_value(b, t)
        tup = check_type(t)
        unless tup.is_a?(TupleClass)
          raise ValueError, 'not a tuple type'
        end
        unless tup.components.length == @components.length
          raise ValueError, 'tuple mismatch'
        end

        res = []
        tup.components.each_with_index do |wireType, i|
          if i >= @components.length
            wireType.decode_value(b, wireType)
          else
            res << @components[i].decode_value(b, wireType)
          end
        end
        res
      end

      def id
        TypeIds::Record
      end

      def display
        d = @components.map { |item| item.display() }
        "record {#{d.join(';')}}"
      end
    end

    # Represents an IDL Variant
    class VariantClass < ConstructType
      attr_accessor :fields

      def initialize(field)
        super()
        labels = field.keys.map { |key| Utils.label_hash(key) }
        raise ValueError, 'Duplicate field ID' unless labels.uniq.size == labels.size

        @fields = field.sort_by { |kv| IcAgent::Utils.label_hash(kv[0]) }.to_h
      end

      def covariant(x)
        return false unless x.is_a?(Hash) && x.length == 1 && @fields.key?(x.keys.first)

        @fields.each do |k, v|
          next if !x.key?(k) || v.covariant(x[k])

          return false
        end

        true
      end

      def encode_value(val)
        idx = 0
        @fields.each do |name, ty|
          if val.key?(name)
            count = LEB128.encode_unsigned(idx).string
            buf = ty.encode_value(val[name])
            return count + buf
          end

          idx += 1
        end
        raise "Variant has no data: #{val}"
      end

      def _build_type_table_impl(type_table)
        @fields.each do |_, v|
          v.build_type_table(type_table)
        end
        opCode = LEB128.encode_signed(TypeIds::Variant).string
        length = LEB128.encode_unsigned(@fields.length).string
        fields = ''.b
        @fields.each do |k, v|
          fields += LEB128.encode_unsigned(IcAgent::Utils.label_hash(k)).string + v.encode_type(type_table)
        end
        type_table.add(self, opCode + length + fields)
      end

      def decode_value(b, t)
        variant = check_type(t)
        raise 'Not a variant type' unless variant.is_a?(VariantClass)

        idx = IcAgent::Candid.leb128u_decode(b)
        raise "Invalid variant index: #{idx}" if idx >= variant.fields.length

        keys = variant.fields.keys
        wireHash = keys[idx]
        wireType = variant.fields[wireHash]

        @fields.each do |key, expectType|
          next unless IcAgent::Utils.label_hash(wireHash) == IcAgent::Utils.label_hash(key)

          ret = {}
          value = expectType ? expectType.decode_value(b, wireType) : nil
          ret[key] = value
          return ret
        end

        raise "Cannot find field hash #{wireHash}"
      end

      def name
        fields = @fields.map { |k, v| "#{k}:#{v.name || ''}" }.join(';')
        "variant {#{fields}}"
      end

      def id
        TypeIds::Variant
      end

      def display
        d = {}
        @fields.each do |k, v|
          d[k] = v.name || ''
        end
        "variant #{d}"
      end
    end

    # Represents a reference to an IDL type, used for defining recursive data types.
    require_relative 'candid/recursive'

    #Represents an IDL Func reference
    class FuncClass < ConstructType
      attr_accessor :arg_types, :ret_types, :annotations

      def initialize(arg_types, ret_types, annotations)
        super()
        @arg_types = arg_types
        @ret_types = ret_types
        @annotations = annotations
      end

      def covariant(x)
        x.is_a?(Array) && x.length == 2 && x[0] &&
          (x[0].is_a?(String) ? IcAgent::Principal.from_str(x[0]) : IcAgent::Principal.from_hex(x[0].unpack('H*').first)).is_a?(IcAgent::Principal) &&
          x[1].is_a?(String)
      end

      def encode_value(vals)
        principal = vals[0]
        method_name = vals[1]
        tag = [1].pack('C')
        if principal.is_a?(String)
          buf = IcAgent::Principal.from_str(principal).bytes
        elsif principal.is_a?(String)
          buf = principal
        else
          raise ArgumentError, 'Principal should be string or bytes.'
        end
        l = LEB128.encode_unsigned(buf.length).string
        canister = tag + l + buf

        method = method_name.encode
        method_len = LEB128.encode_unsigned(method.bytesize).string
        tag + canister + method_len + method
      end

      def _build_type_table_impl(type_table)
        @arg_types.each { |arg| arg.build_type_table(type_table) }
        @ret_types.each { |ret| ret.build_type_table(type_table) }

        op_code = LEB128.encode_signed(TypeIds::Func).string
        arg_len = LEB128.encode_unsigned(@arg_types.length).string
        args = ''
        @arg_types.each { |arg| args += arg.encode_type(type_table) }
        ret_len = LEB128.encode_unsigned(@ret_types.length).string
        rets = ''
        @ret_types.each { |ret| rets += ret.encode_type(type_table) }
        ann_len = LEB128.encode_unsigned(@annotations.length).string
        anns = ''
        @annotations.each { |a| anns += _encode_annotation(a) }
        type_table.add(self, op_code + arg_len + args + ret_len + rets + ann_len + anns)
      end

      def decode_value(b, t)
        x = IcAgent::Candid.safe_read_byte(b)
        raise ArgumentError, 'Cannot decode function reference' unless x == '01'

        res = IcAgent::Candid.safe_read_byte(b)
        raise ArgumentError, 'Cannot decode principal' unless res == '01'

        length = IcAgent::Candid.leb128u_decode(b)
        canister = IcAgent::Principal.from_hex(IcAgent::Candid.safe_read(b, length)).to_str
        mLen = IcAgent::Candid.leb128u_decode(b)
        buf =  IcAgent::Candid.safe_read(b, mLen)
        method = [buf].pack('H*')

        [canister, method]
      end

      def name
        args = @arg_types.map { |arg| arg.name }.join(', ')
        rets = @ret_types.map { |ret| ret.name }.join(', ')
        anns = @annotations.join(' ')
        "(#{args}) → (#{rets}) #{anns}"
      end

      def id
        TypeIds::Func
      end

      def display
        args = @arg_types.map { |arg| arg.display }.join(', ')
        rets = @ret_types.map { |ret| ret.display }.join(', ')
        anns = @annotations.join(' ')
        "(#{args}) → (#{rets}) #{anns}"
      end

      def _encode_annotation(ann)
        if ann == 'query'
          return [1].pack('C')
        elsif ann == 'oneway'
          return [2].pack('C')
        else
          raise 'Illeagal function annotation'
        end
      end
    end

    # Represents an IDL Service reference
    class ServiceClass < ConstructType
      def initialize(field)
        super()
        @fields = Hash[field.sort_by { |k, _| IcAgent::Utils.label_hash(k.to_s) }]
      end

      def covariant(x)
        if x.is_a?(String)
          p = IcAgent::Principal.from_str(x)
        elsif x.is_a?(Array)
          p = IcAgent::Principal.from_hex(x.pack('C*').unpack1('H*'))
        else
          raise ArgumentError, 'only support string or bytes format'
        end
        p.is_a?(IcAgent::Principal)
      end

      def encode_value(val)
        tag = [1].pack('C')
        if val.is_a?(String)
          buf = IcAgent::Principal.from_str(val).bytes
        elsif val.is_a?(Array)
          buf = val
        else
          raise ArgumentError, 'Principal should be string or bytes.'
        end
        l = LEB128.encode_unsigned(buf.length).string
        tag + l + buf
      end

      def _build_type_table_impl(type_table)
        @fields.each_value { |v| v.build_type_table(type_table) }
        op_code = LEB128.encode_signed(TypeIds::Service).string
        length = LEB128.encode_unsigned(@fields.length).string
        fields = ''.b
        @fields.each { |k, v|
          fields += LEB128.encode_unsigned(k.to_s.bytesize).string + k.to_s + v.encode_type(type_table)
        }
        type_table.add(self, op_code + length + fields)
      end

      def decode_value(b, t)
        res = IcAgent::Candid.safe_read_byte(b)
        raise ArgumentError, 'Cannot decode principal' unless res == '01'

        length = IcAgent::Candid.leb128u_decode(b)
        IcAgent::Principal.from_hex(IcAgent::Candid.safe_read(b, length)).to_str
      end

      def name
        fields = @fields.map { |k, v| "#{k} : #{v.name}" }.join(', ')
        "service #{fields}"
      end

      def id
        TypeIds::Service
      end
    end

    #####################

    class Pipe
      def initialize(buffer = '', length = 0)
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

    class BaseTypes
      def self.method_missing(method_name)
        case method_name.to_s
        when 'null'
          return NullClass.new
        when 'empty'
          return EmptyClass.new
        when 'bool'
          return BoolClass.new
        when 'int'
          return IntClass.new
        when 'reserved'
          return ReservedClass.new
        when 'nat'
          return NatClass.new
        when 'text'
          return TextClass.new
        when 'principal'
          return PrincipalClass.new
        when 'float32'
          return FloatClass.new(32)
        when 'float64'
          return FloatClass.new(64)
        when 'int8'
          return FixedIntClass.new(8)
        when 'int16'
          return FixedIntClass.new(16)
        when 'int32'
          return FixedIntClass.new(32)
        when 'int64'
          return FixedIntClass.new(64)
        when 'nat8'
          return FixedNatClass.new(8)
        when 'nat16'
          return FixedNatClass.new(16)
        when 'nat32'
          return FixedNatClass.new(32)
        when 'nat64'
          return FixedNatClass.new(64)
        else
          puts "Method #{method_name} is not defined"
        end
      end

      def self.tuple(*types)
        TupleClass.new(*types)
      end

      def self.vec(t)
        VecClass.new(t)
      end

      def self.opt(t)
        OptClass.new(t)
      end

      def self.record(t)
        RecordClass.new(t)
      end

      def self.variant(fields)
        VariantClass.new(fields)
      end

      def self.rec
        RecClass.new
      end

      def self.func(args, ret, annotations)
        FuncClass.new(args, ret, annotations)
      end

      def self.service(t)
        ServiceClass.new(t)
      end
    end

    require_relative 'candid/codec'
  end
end
