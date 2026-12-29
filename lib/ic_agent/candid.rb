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

    require_relative 'candid/primitive'
    require_relative 'candid/constructed'
    require_relative 'candid/pipe'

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
          super
        end
      end

      def self.tuple(*types)
        TupleClass.new(*types)
      end

      def self.blob
        BlobClass.new(nat8)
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
