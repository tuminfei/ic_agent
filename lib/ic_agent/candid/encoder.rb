module IcAgent
  class Candid
    def self.encode(params)
      encode_bytes(params).unpack1('H*')
    end

    # DIDL, one vec nat8 definition and one argument referencing type 0.
    BLOB_HEADER = "DIDL\x01\x6d\x7b\x01\x00".b.freeze
    private_constant :BLOB_HEADER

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

      fields = params.map { |param| [param[:type], param[:value]] }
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
