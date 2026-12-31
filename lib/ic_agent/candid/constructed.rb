module IcAgent
  class Candid
    # A zero-length vector has no values on which to run decode_value.
    # Compare the wire fields structurally, recording recursive pairs once.
    module WireTypes
      module_function

      def sequence?(wire, view, seen)
        view.each_with_index.all? do |type, i|
          wire[i] ? compatible?(wire[i], type, seen) : type.is_a?(OptClass) || type.is_a?(ReservedClass)
        end
      end

      def compatible?(wire, view, seen = {})
        wire = wire.get_type if wire.is_a?(RecClass)
        view = view.get_type if view.is_a?(RecClass)
        return true if view.is_a?(ReservedClass) || wire.is_a?(EmptyClass) || wire.equal?(view)
        # Match OptClass's legacy variant promotion even when no values follow.
        if wire.is_a?(VariantClass) && view.is_a?(OptClass) && view.element_type.is_a?(VariantClass)
          return compatible?(wire, view.element_type, seen)
        end
        return false unless wire && view && wire.id == view.id

        pair = [wire, view]
        return true if seen[pair]

        seen[pair] = true
        case view
        when FuncClass
          wire.annotations == view.annotations &&
            sequence?(view.arg_types, wire.arg_types, seen) && sequence?(wire.ret_types, view.ret_types, seen)
        when ServiceClass
          view.fields.all? do |method, type|
            candidate = wire.fields[method.to_s] || wire.fields[method]
            candidate && compatible?(candidate, type, seen)
          end
        when VecClass, OptClass
          compatible?(wire.element_type, view.element_type, seen)
        when RecordClass, VariantClass
          required, available = view.is_a?(VariantClass) ? [wire, view] : [view, wire]
          by_id = available.fields.transform_keys { |key| available.field_id(key) }
          required.fields.all? do |key, field|
            other = by_id[required.field_id(key)]
            if view.is_a?(VariantClass)
              other && compatible?(field, other, seen)
            elsif other
              compatible?(other, field, seen)
            else
              field.is_a?(OptClass)
            end
          end
        else
          true
        end
      end
    end

    # Represents an IDL Array
    class VecClass < ConstructType
      def element_type
        @interior_type
      end

      def initialize(type)
        super()
        @interior_type = type
      end

      def covariant(x)
        x.is_a?(Enumerable) && !x.any? { |item| !@interior_type.covariant(item) }
      end

      def encode_value(val)
        length = LEB128.encode_unsigned(val.length).string.b
        vec = val.map { |v| @interior_type.encode_value(v) }
        (length + vec.join).b
      end

      def _build_type_table_impl(type_table)
        @interior_type.build_type_table(type_table)
        op_code = LEB128.encode_signed(TypeIds::Vec).string.b
        buffer = @interior_type.encode_type(type_table)
        type_table.add(self, op_code + buffer)
      end

      def decode_value(b, t)
        vec = check_type(t)
        raise 'Not a vector type' unless vec.is_a?(VecClass)

        length = IcAgent::Candid.leb128u_decode(b)
        b.count!(length)
        wire_type = vec.element_type
        # Preserve the legacy integer array and collection budget. Avoid a
        # temporary String and scalar decoder invocation for every byte.
        if @interior_type.instance_of?(FixedNatClass) && @interior_type.id == TypeIds::Nat8 &&
           wire_type.instance_of?(FixedNatClass) && wire_type.id == TypeIds::Nat8
          return b.read_bytes(length).bytes
        end

        if length.zero? && !WireTypes.compatible?(wire_type, @interior_type)
          raise ValueError, 'Incompatible vector element type'
        end

        # Do not reserve an attacker-provided length for large/truncated input.
        return Array.new(length) { @interior_type.decode_value(b, wire_type) } if length <= 1024

        values = []
        length.times { values << @interior_type.decode_value(b, wire_type) }
        values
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

    # Explicit view of vec nat8. The wire type and legacy array view are unchanged.
    class BlobClass < VecClass
      def covariant(value)
        value.is_a?(String) && value.encoding == Encoding::BINARY
      end

      def encode_value(value)
        LEB128.encode_unsigned(value.bytesize).string.b << value
      end

      def decode_value(pipe, wire)
        vec = check_type(wire)
        unless vec.is_a?(VecClass) && vec.element_type.is_a?(FixedNatClass) && vec.element_type.id == TypeIds::Nat8
          raise ValueError, 'Expected vec nat8'
        end

        pipe.read_blob(IcAgent::Candid.leb128u_decode(pipe))
      end
    end

    # Represents an IDL Option
    class OptClass < ConstructType
      def element_type
        @type
      end

      def initialize(type)
        super()
        @type = type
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
        op_code = LEB128.encode_signed(TypeIds::Opt).string.b
        buffer = @type.encode_type(type_table)
        type_table.add(self, op_code + buffer)
      end

      def decode_value(b, t)
        opt = check_type(t)
        # Older management replies encode change.details as a required variant.
        return [@type.decode_value(b, t)] if opt.is_a?(VariantClass) && @type.is_a?(VariantClass)

        raise ValueError, 'Not an option type' unless opt.is_a?(OptClass)

        flag = b.byte
        if flag == 0
          []
        elsif flag == 1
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

    # DID text labels can look like the legacy numeric Ruby key "_7_".
    # Keep their resolved wire IDs separate from user-facing Hash keys.
    module FieldIds
      def field_id(key)
        @field_ids ? @field_ids.fetch(key) : Utils.label_hash(key)
      end

      def initialize(field, ids = nil)
        super()
        @field_ids = ids
        labels = field.keys.map { |key| field_id(key) }
        raise ValueError, 'Duplicate field ID' unless labels.uniq.size == labels.size

        @fields = field.sort_by { |key, _| field_id(key) }.to_h
      end

      # TypeTable uses names as keys. Quoted labels must not inject field separators.
      def self.label(key)
        text = key.to_s
        /\A[A-Za-z_][A-Za-z_0-9]*\z/.match?(text) ? text : text.dump
      end

      def field_name(key)
        field_id(key) == Utils.label_hash(key) ? FieldIds.label(key) : key.dump
      end
    end

    # Represents an IDL Record
    class RecordClass < ConstructType
      attr_reader :fields

      include FieldIds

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

        op_code = LEB128.encode_signed(TypeIds::Record).string.b
        length = LEB128.encode_unsigned(@fields.size).string.b

        fields = @fields.map { |k, v|
          LEB128.encode_unsigned(field_id(k)).string.b + v.encode_type(type_table)
        }.join.b
        type_table.add(self, op_code + length + fields)
      end

      def decode_value(b, t)
        record = check_type(t)
        raise ArgumentError, 'Not a record type' unless record.is_a?(RecordClass)

        expected = @fields.keys.to_h { |name| [field_id(name), name] }
        result = {}
        record.fields.each do |wire_key, wire_type|
          key = expected.delete(record.field_id(wire_key))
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
        fields = @fields.map { |k, v| "#{field_name(k)}:#{v.name}" }.join(';')
        "record {#{fields}}"
      end

      def id
        TypeIds::Record
      end

      def display
        d = {}
        @fields.each { |_k, v| d[v] = v.display }
        "record #{d}"
      end
    end

    # Represents Tuple, a syntactic sugar for Record.
    class TupleClass < RecordClass
      attr_accessor :components

      def initialize(*components)
        x = {}
        components.each_with_index do |v, i|
          x["_#{i}_"] = v
        end
        super(x)
        @components = components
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
          bufs << @components[i].encode_value(val[i]).b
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

        Array.new(@components.length) do |i|
          @components[i].decode_value(b, tup.components[i])
        end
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

      include FieldIds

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
            count = LEB128.encode_unsigned(idx).string.b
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
        opCode = LEB128.encode_signed(TypeIds::Variant).string.b
        length = LEB128.encode_unsigned(@fields.length).string.b
        fields = ''.b
        @fields.each do |k, v|
          fields += LEB128.encode_unsigned(field_id(k)).string.b + v.encode_type(type_table)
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
          next unless variant.field_id(wireHash) == field_id(key)

          ret = {}
          value = expectType ? expectType.decode_value(b, wireType) : nil
          ret[key] = value
          return ret
        end

        raise ValueError, "Unknown variant field #{wireHash}"
      end

      def name
        fields = @fields.map { |k, v| "#{field_name(k)}:#{v.name || ''}" }.join(';')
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
    require_relative 'recursive'

    #Represents an IDL Func reference
    class FuncClass < ConstructType
      attr_accessor :arg_types, :ret_types, :annotations

      def initialize(arg_types, ret_types, annotations)
        super()
        unless annotations.is_a?(Array) && annotations.size <= 1 && (annotations - %w[query oneway composite_query]).empty?
          raise ValueError, 'Invalid function annotations'
        end
        raise ValueError, 'Oneway method has results' if annotations == ['oneway'] && !ret_types.empty?

        @arg_types = arg_types
        @ret_types = ret_types
        @annotations = annotations
      end

      def covariant(x)
        x.is_a?(Array) && x.length == 2 && x[0] &&
          (x[0].is_a?(String) ? IcAgent::Principal.from_str(x[0]) : IcAgent::Principal.from_hex(PrincipalClass.pack_bytes(x[0]).unpack1('H*'))).is_a?(IcAgent::Principal) &&
          x[1].is_a?(String)
      end

      def encode_value(vals)
        principal = vals[0]
        method_name = vals[1]
        tag = [1].pack('C')
        if principal.is_a?(String)
          buf = IcAgent::Principal.from_str(principal).bytes
        elsif principal.is_a?(Array)
          buf = PrincipalClass.pack_bytes(principal)
        else
          raise ArgumentError, 'Principal should be string or bytes.'
        end
        l = LEB128.encode_unsigned(buf.length).string.b
        canister = tag + l + buf

        method = method_name.encode('UTF-8').b
        method_len = LEB128.encode_unsigned(method.bytesize).string.b
        tag + canister + method_len + method
      end

      def _build_type_table_impl(type_table)
        @arg_types.each { |arg| arg.build_type_table(type_table) }
        @ret_types.each { |ret| ret.build_type_table(type_table) }

        op_code = LEB128.encode_signed(TypeIds::Func).string.b
        arg_len = LEB128.encode_unsigned(@arg_types.length).string.b
        args = ''
        @arg_types.each { |arg| args += arg.encode_type(type_table) }
        ret_len = LEB128.encode_unsigned(@ret_types.length).string.b
        rets = ''
        @ret_types.each { |ret| rets += ret.encode_type(type_table) }
        ann_len = LEB128.encode_unsigned(@annotations.length).string.b
        anns = ''
        @annotations.each { |a| anns += _encode_annotation(a) }
        type_table.add(self, op_code + arg_len + args + ret_len + rets + ann_len + anns)
      end

      def decode_value(b, wire)
        raise ValueError, 'Incompatible func reference' unless WireTypes.compatible?(wire, self)

        x = b.byte
        raise ArgumentError, 'Cannot decode function reference' unless x == 1

        res = b.byte
        raise ArgumentError, 'Cannot decode principal' unless res == 1

        length = IcAgent::Candid.leb128u_decode(b)
        canister = IcAgent::Principal.new(bytes: b.read_bytes(length)).to_str
        mLen = IcAgent::Candid.leb128u_decode(b)
        buf =  b.read_bytes(mLen)
        method = buf.force_encoding('UTF-8')
        raise ValueError, 'Invalid function name' unless method.valid_encoding?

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
        elsif ann == 'composite_query'
          return [3].pack('C')
        else
          raise ValueError, 'Illegal function annotation'
        end
      end
    end

    # Represents an IDL Service reference
    class ServiceClass < ConstructType
      attr_reader :fields

      def initialize(field)
        super()
        @fields = Hash[field.sort_by { |k, _| k.to_s.b }]
      end

      def covariant(x)
        if x.is_a?(String)
          p = IcAgent::Principal.from_str(x)
        elsif x.is_a?(Array)
          p = IcAgent::Principal.from_hex(PrincipalClass.pack_bytes(x).unpack1('H*'))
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
          buf = PrincipalClass.pack_bytes(val)
        else
          raise ArgumentError, 'Principal should be string or bytes.'
        end
        l = LEB128.encode_unsigned(buf.length).string.b
        tag + l + buf
      end

      def _build_type_table_impl(type_table)
        @fields.each_value { |v| v.build_type_table(type_table) }
        op_code = LEB128.encode_signed(TypeIds::Service).string.b
        length = LEB128.encode_unsigned(@fields.length).string.b
        fields = ''.b
        @fields.each { |k, v|
          fields += LEB128.encode_unsigned(k.to_s.bytesize).string.b + k.to_s.b + v.encode_type(type_table)
        }
        type_table.add(self, op_code + length + fields)
      end

      def decode_value(b, wire)
        raise ValueError, 'Incompatible service reference' unless WireTypes.compatible?(wire, self)

        res = b.byte
        raise ArgumentError, 'Cannot decode principal' unless res == 1

        length = IcAgent::Candid.leb128u_decode(b)
        IcAgent::Principal.new(bytes: b.read_bytes(length)).to_str
      end

      def name
        fields = @fields.map { |k, v| "#{FieldIds.label(k)} : #{v.name}" }.join(', ')
        "service #{fields}"
      end

      def id
        TypeIds::Service
      end
    end

    #####################
  end
end
