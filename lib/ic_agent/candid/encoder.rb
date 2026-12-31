module IcAgent
  class Candid
    def self.encode(params)
      encode_bytes(params).unpack1('H*')
    end

    # DIDL, one vec nat8 definition and one argument referencing type 0.
    BLOB_HEADER = "DIDL\x01\x6d\x7b\x01\x00".b.freeze
    private_constant :BLOB_HEADER

    # For file/IO consumers only. Agent calls still require complete argument
    # bytes for signing. Never retry a short write on behalf of the sink.
    def self.write_blob(io, value)
      raise TypeError, 'Expected binary blob' unless value.is_a?(String) && value.encoding == Encoding::BINARY

      payload = value.dup.freeze
      header = BLOB_HEADER + LEB128.encode_unsigned(payload.bytesize).string.b
      raise IOError, 'Incomplete Candid header' unless io.write(header) == header.bytesize
      raise IOError, 'Incomplete Candid blob' unless io.write(payload) == payload.bytesize

      header.bytesize + payload.bytesize
    end

    def self.encode_bytes(params)
      if params.instance_of?(Array) && params.size == 1 && params.first.instance_of?(Hash)
        type = params.first[:type]
        if type.instance_of?(BlobClass) && type.element_type.instance_of?(FixedNatClass) &&
           type.element_type.id == TypeIds::Nat8
          value = params.first[:value]
          raise TypeError, "Invalid #{type.display} argument" unless type.covariant(value)

          size = LEB128.encode_unsigned(value.bytesize).string.b
          return String.new(capacity: BLOB_HEADER.bytesize + size.bytesize + value.bytesize,
                            encoding: Encoding::BINARY) << BLOB_HEADER << size << value
        end
      end

      # Fixed-width integers have negative, one-byte signed LEB type IDs.
      # Snapshot the arguments once before validation and encoding.
      fields = params.map { |param| [param[:type], param[:value]] }
      if fields.size > 1 && fields.all? { |type, _| type.instance_of?(FixedNatClass) || type.instance_of?(FixedIntClass) }
        output = PREFIX.b << 0 << LEB128.encode_unsigned(fields.size).string.b
        fields.each { |type, _| output << (type.id & 0x7f) }
        fields.each do |type, value|
          raise TypeError, "Invalid #{type.display} argument" unless type.covariant(value)

          output << type.encode_value(value)
        end
        return output
      end

      table = TypeTable.new
      fields.each { |type, _| type.build_type_table(table) }
      output = PREFIX.b << table.encode << LEB128.encode_unsigned(fields.size).string.b
      fields.each { |type, _| output << type.encode_type(table).b }
      fields.each do |type, value|
        raise TypeError, "Invalid #{type.display} argument" unless type.covariant(value)

        output << type.encode_value(value).b
      end
      output
    end
  end
end
