module IcAgent
  class Candid
    # through Pipe to decode bytes
    def self.leb128u_decode(pipe)
      LEB128.decode_unsigned(read_leb(pipe))
    end

    def self.leb128i_decode(pipe)
      LEB128.decode_signed(read_leb(pipe))
    end

    def self.read_leb(pipe)
      bytes = ''.b
      loop do
        raise ValueError, 'Candid integer limit' if bytes.bytesize >= 1024

        byte = safe_read_byte(pipe).hex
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
        if ty >= raw_table.length
          raise ValueError, 'type index out of range'
        end

        t = get_type(raw_table, table, entry[1])
        if t.nil?
          t = table[t]
        end
        return BaseTypes::vec(t)
      elsif ty == TypeIds::Opt
        if ty >= raw_table.length
          raise ValueError, 'type index out of range'
        end

        t = get_type(raw_table, table, entry[1])
        if t.nil?
          t = table[t]
        end
        return BaseTypes::opt(t)
      elsif ty == TypeIds::Record
        fields = {}
        entry[1].each do |hash, t|
          name = "_#{hash.to_s}_"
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
          name = "_#{hash.to_s}_"
          if t >= raw_table.length
            raise ValueError, 'type index out of range'
          end

          temp = get_type(raw_table, table, t)
          fields[name] = temp
        end
        return BaseTypes::variant(fields)
      elsif ty == TypeIds::Func
        return BaseTypes::func([], [], [])
      elsif ty == TypeIds::Service
        return BaseTypes::service({})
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
          2.times do
            fun_len = leb128u_decode(pipe)
            fun_len.times { leb128i_decode(pipe) }
          end

          ann_len = leb128u_decode(pipe)
          safe_read(pipe, ann_len)
          type_table << [ty, nil]
        elsif ty == TypeIds::Service
          serv_len = leb128u_decode(pipe)

          serv_len.times do
            l = leb128u_decode(pipe)
            safe_read(pipe, l)
            leb128i_decode(pipe)
          end

          type_table << [ty, nil]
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

    # @param [Object] params = [{type, value}]
    # @return data = b'DIDL' + len(params) + encoded types + encoded values
    def self.encode(params)
      arg_types = []
      args = []
      params.each do |p|
        arg_types << p[:type]
        args << p[:value]
      end

      if arg_types.length != args.length
        raise ValueError, 'Wrong number of message arguments'
      end

      typetable = TypeTable.new

      arg_types.each do |item|
        item.build_type_table(typetable)
      end

      pre = unicode_to_hex(PREFIX)
      table = unicode_to_hex(typetable.encode())
      length = leb128_string_hex(args.length)

      typs = ''
      arg_types.each do |t|
        typs += unicode_to_hex(t.encode_type(typetable))
      end

      vals = ''
      args.each_with_index do |arg, i|
        t = arg_types[i]
        unless t.covariant(args[i])
          raise TypeError, "Invalid #{t.display} argument: #{args[i]}"
        end

        vals += unicode_to_hex(t.encode_value(args[i]))
      end

      return pre + table + length + typs + vals
    end

    # @param [Object] data: decode a bytes value
    # @param [nil] ret_types
    # def decode(retTypes, data):
    def self.decode(data, ret_types = nil)
      raise ValueError, 'Candid input limit' if data.bytesize > 32 * 1024 * 1024
      raise ValueError, 'Invalid Candid hex' unless data.bytesize.even? && data.ascii_only? && data.match?(/\A[0-9a-fA-F]*\z/)

      pipe = Pipe.new(data.downcase)
      if data.length < PREFIX.length
        raise ValueError, 'Message length smaller than prefix number'
      end

      prefix_buffer = [safe_read(pipe, PREFIX.length)].pack('H*')

      if prefix_buffer != PREFIX
        raise ValueError, "Wrong prefix:#{prefix_buffer}expected prefix: DIDL"
      end

      raw_table, raw_types = read_type_table(pipe)

      if ret_types
        if ret_types.class != Array
          ret_types = [ret_types]
        end
        if raw_types.length < ret_types.length
          raise ValueError, 'Wrong number of return value'
        end
      end

      table = []
      raw_table.length.times do
        table.append(BaseTypes.rec)
      end

      raw_table.each_with_index do |entry, i|
        t = build_type(raw_table, table, entry)
        table[i].fill(t)
      end

      types = []
      raw_types.each do |t|
        types.append(get_type(raw_table, table, t))
      end

      outputs = []
      types.each_with_index do |t, i|
        expected = ret_types&.fetch(i, nil) || t
        value = expected.decode_value(pipe, t)
        outputs << { 'type' => expected.name, 'value' => value } if !ret_types || i < ret_types.length
      end
      raise ValueError, 'Trailing Candid bytes' unless pipe.end?

      outputs
    end

    def self.encode_bytes(params)
      [encode(params)].pack('H*')
    end

    def self.decode_bytes(bytes, ret_types = nil)
      raise ValueError, 'Candid input limit' if bytes.bytesize > 16 * 1024 * 1024

      decode(bytes.unpack1('H*'), ret_types)
    end
  end
end
