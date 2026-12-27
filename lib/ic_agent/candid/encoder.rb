module IcAgent
  class Candid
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
        unless t.covariant(arg)
          raise TypeError, "Invalid #{t.display} argument: #{arg}"
        end

        vals += unicode_to_hex(t.encode_value(arg))
      end

      return pre + table + length + typs + vals
    end

    # @param [Object] data: decode a bytes value
    # @param [nil] ret_types
    def self.encode_bytes(params)
      [encode(params)].pack('H*')
    end
  end
end
