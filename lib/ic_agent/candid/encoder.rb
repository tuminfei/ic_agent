module IcAgent
  class Candid
    def self.encode(params)
      encode_bytes(params).unpack1('H*')
    end

    def self.encode_bytes(params)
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
