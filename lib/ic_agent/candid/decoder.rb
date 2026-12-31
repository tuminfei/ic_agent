module IcAgent
  class Candid
    def self.decode(data, ret_types = nil, blob_limit: 16 * 1024 * 1024)
      raise ValueError, 'Candid input limit' if data.bytesize > 32 * 1024 * 1024
      raise ValueError, 'Invalid Candid hex' unless data.bytesize.even? && data.ascii_only? && data.match?(/\A[0-9a-fA-F]*\z/)

      decode_bytes([data].pack('H*'), ret_types, blob_limit: blob_limit)
    end

    def self.decode_bytes(bytes, ret_types = nil, exact_arity: false, blob_limit: 16 * 1024 * 1024)
      raise ValueError, 'Candid input limit' if bytes.bytesize > 16 * 1024 * 1024
      raise ValueError, 'Message length smaller than prefix number' if bytes.bytesize < 2

      bytes = bytes.b.freeze unless bytes.frozen? && bytes.encoding == Encoding::BINARY
      pipe = Pipe.new(bytes, binary: true, blob_limit: blob_limit)
      raise ValueError, 'Expected DIDL prefix' unless pipe.read_bytes(PREFIX.bytesize) == PREFIX

      # A single canonical vec nat8 is self-contained. Retain the ordinary
      # decoder for projections, recursive tables and all noncanonical forms.
      blob = ret_types.instance_of?(Array) && ret_types.size == 1 ? ret_types.first : ret_types
      if blob.instance_of?(BlobClass) && blob.element_type.instance_of?(FixedNatClass) &&
         blob.element_type.id == TypeIds::Nat8 && bytes.byteslice(0, BLOB_HEADER.bytesize).b == BLOB_HEADER
        pipe.read_bytes(BLOB_HEADER.bytesize - PREFIX.bytesize)
        value = pipe.read_blob(leb128u_decode(pipe))
        raise ValueError, 'Trailing Candid bytes' unless pipe.end?

        return [{ 'type' => blob.name, 'value' => value }]
      end

      types = wire_types(pipe, bytes)
      if ret_types
        ret_types = [ret_types] unless ret_types.instance_of?(Array)
        if exact_arity && types.size != ret_types.size
          raise DecodeError, 'Unexpected Candid result count'
        end
        raise ValueError, 'Wrong number of return value' if types.size < ret_types.size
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

    # Reuse one exact, bounded wire description. Do not retain a slice of a
    # response, the caller's expected types, the decoder or any decoded value.
    def self.wire_types(pipe, bytes)
      previous = @last_wire
      if previous && bytes.start_with?(previous[0])
        pipe.read_bytes(previous[0].bytesize - PREFIX.bytesize)
        pipe.count!(previous[1])
        return previous[2]
      end

      raw_table, raw_types = read_type_table(pipe)
      table = Array.new(raw_table.size) { BaseTypes.rec }
      raw_table.each_with_index { |entry, i| table[i].fill(build_type(raw_table, table, entry)) }
      types = raw_types.map { |t| get_type(raw_table, table, t) }
      length = bytes.bytesize - pipe.length
      if length <= 1024 && raw_table.size.between?(1, 64) && types.size <= 32
        header = bytes.byteslice(0, length).unpack('C*').pack('C*')
        @last_wire = Ractor.make_shareable([header, pipe.item_count, types])
      end
      types
    end
    private_class_method :wire_types
  end
end
