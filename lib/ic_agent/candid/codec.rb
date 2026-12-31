module IcAgent
  class Candid
    # through Pipe to decode bytes
    def self.leb128u_decode(pipe)
      decode_integer(pipe, false)
    end

    def self.leb128i_decode(pipe)
      decode_integer(pipe, true)
    end

    # Read directly from the bounded byte stream without a StringIO per field.
    def self.decode_integer(pipe, signed)
      value = 0
      shift = 0
      while shift < 7 * 1024
        byte = pipe.byte
        value |= (byte & 127) << shift
        shift += 7
        next if byte >= 128

        return signed && byte >= 64 ? value - (1 << shift) : value
      end
      raise ValueError, 'Candid integer limit'
    end
    private_class_method :decode_integer

    def self.read_leb(pipe)
      bytes = ''.b
      loop do
        raise ValueError, 'Candid integer limit' if bytes.bytesize >= 1024

        byte = pipe.byte
        bytes << byte
        break if byte < 128
      end
      StringIO.new(bytes)
    end

    def self.safe_read(pipe, num)
      raise ArgumentError, 'unexpected end of buffer' if pipe.length < num

      pipe.read(num)
    end

    def self.safe_read_byte(pipe)
      raise ArgumentError, 'unexpected end of buffer' if pipe.length < 1

      pipe.readbyte
    end

    def self.leb128_string_hex(p_str)
      LEB128.encode_unsigned(p_str).string.unpack1('H*')
    end

    def self.unicode_to_hex(u_code)
      u_code.unpack1('H*')
    end

    def self.build_type(raw_table, table, entry)
      ty = entry[0]
      if ty == TypeIds::Vec
        return BaseTypes.vec(get_type(raw_table, table, entry[1]))
      elsif ty == TypeIds::Opt
        return BaseTypes.opt(get_type(raw_table, table, entry[1]))
      elsif ty == TypeIds::Record
        fields = {}
        entry[1].each do |hash, t|
          name = "_#{hash}_"
          if t >= raw_table.length
            raise ValueError, 'type index out of range'
          end

          temp = get_type(raw_table, table, t)
          fields[name] = temp
        end
        record = BaseTypes::record(fields)
        tup = record.try_as_tuple()
        if tup.is_a?(Array)
          return BaseTypes::tuple(*tup)
        else
          return record
        end
      elsif ty == TypeIds::Variant
        fields = {}
        entry[1].each do |hash, t|
          name = "_#{hash}_"
          if t >= raw_table.length
            raise ValueError, 'type index out of range'
          end

          temp = get_type(raw_table, table, t)
          fields[name] = temp
        end
        return BaseTypes::variant(fields)
      elsif ty == TypeIds::Func
        args, results, annotations = entry[1]
        resolve = ->(t) { get_type(raw_table, table, t) }
        return BaseTypes.func(args.map(&resolve), results.map(&resolve), annotations)
      elsif ty == TypeIds::Service
        fields = entry[1].transform_values do |index|
          unless index >= 0 && raw_table.dig(index, 0) == TypeIds::Func
            raise ValueError, 'Expected function type in service'
          end
          table.fetch(index)
        end
        return BaseTypes.service(fields)
      else
        raise ValueError, "Illegal op_code: #{ty}"
      end
    end

    def self.read_type_table(pipe)
      type_table = []

      type_table_len = leb128u_decode(pipe).to_i
      raise ValueError, 'Candid type table limit' if type_table_len > 10_000
      type_table_len.times do
        ty = leb128i_decode(pipe)

        if [TypeIds::Opt, TypeIds::Vec].include?(ty)
          t = leb128i_decode(pipe)
          type_table << [ty, t]
        elsif [TypeIds::Record, TypeIds::Variant].include?(ty)
          fields = []
          obj_length = leb128u_decode(pipe)
          prev_hash = -1

          pipe.count!(obj_length)
          obj_length.times do
            hash = leb128u_decode(pipe)

            if hash >= 2**32
              raise ValueError, 'field id out of 32-bit range'
            end

            if prev_hash.is_a?(Integer) && prev_hash >= hash
              raise ValueError, 'field id collision or not sorted'
            end

            prev_hash = hash
            t = leb128i_decode(pipe)
            fields << [hash, t]
          end

          type_table << [ty, fields]
        elsif ty == TypeIds::Func
          lists = Array.new(2) do
            size = leb128u_decode(pipe)
            pipe.count!(size)
            Array.new(size) { leb128i_decode(pipe) }
          end
          count = leb128u_decode(pipe)
          raise ValueError, 'Invalid function annotations' if count > 1

          annotations = Array.new(count) do
            { 1 => 'query', 2 => 'oneway', 3 => 'composite_query' }.fetch(pipe.byte) do
              raise ValueError, 'Unknown function annotation'
            end
          end
          raise ValueError, 'Oneway method has results' if annotations == ['oneway'] && !lists.last.empty?

          type_table << [ty, [*lists, annotations]]
        elsif ty == TypeIds::Service
          size = leb128u_decode(pipe)
          pipe.count!(size)
          methods = {}
          previous = nil
          size.times do
            name = pipe.read_bytes(leb128u_decode(pipe)).force_encoding('UTF-8')
            raise ValueError, 'Invalid service method' unless name.valid_encoding? && (!previous || previous < name)

            previous = name
            methods[name] = leb128i_decode(pipe)
          end
          type_table << [ty, methods]
        else
          raise ValueError, "Illegal op_code: #{ty}"
        end
      end

      raw_list = []
      types_len = leb128u_decode(pipe).to_i

      pipe.count!(types_len)
      types_len.times do
        raw_list << leb128i_decode(pipe)
      end

      [type_table, raw_list]
    end

    def self.get_type(raw_table, table, t)
      if t < -24
        raise ValueError, 'not supported type'
      end

      if t < 0
        case t
        when -1
          return BaseTypes.null
        when -2
          return BaseTypes.bool
        when -3
          return BaseTypes.nat
        when -4
          return BaseTypes.int
        when -5
          return BaseTypes.nat8
        when -6
          return BaseTypes.nat16
        when -7
          return BaseTypes.nat32
        when -8
          return BaseTypes.nat64
        when -9
          return BaseTypes.int8
        when -10
          return BaseTypes.int16
        when -11
          return BaseTypes.int32
        when -12
          return BaseTypes.int64
        when -13
          return BaseTypes.float32
        when -14
          return BaseTypes.float64
        when -15
          return BaseTypes.text
        when -16
          return BaseTypes.reserved
        when -17
          return BaseTypes.empty
        when -24
          return BaseTypes.principal
        else
          raise ValueError, "Illegal op_code: #{t}"
        end
      end

      if t >= raw_table.length
        raise ValueError, 'type index out of range'
      end

      return table[t]
    end

    require_relative 'encoder'
    require_relative 'decoder'
  end
end
