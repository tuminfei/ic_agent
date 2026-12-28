module IcAgent
  class Candid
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

    def self.decode_bytes(bytes, ret_types = nil)
      raise ValueError, 'Candid input limit' if bytes.bytesize > 16 * 1024 * 1024

      decode(bytes.unpack1('H*'), ret_types)
    end
  end
end
