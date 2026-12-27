# frozen_string_literal: true

require_relative '../lib/ic_agent/cbor'

codec = IcAgent::CBOR
# RFC 8949 Appendix A primitives and a synthetic self-described IC map.
vectors = {
  '00' => 0, '1818' => 24, '1903e8' => 1000, '1a000f4240' => 1_000_000,
  '1bffffffffffffffff' => 2**64 - 1, '3903e7' => -1000, '62c3bc' => 'ü',
  '430080ff' => "\0\x80\xff".b, '83f4f5f6' => [false, true, nil],
  'd9d9f7a1636172674100' => codec::Tagged.new(55_799, { 'arg' => "\0".b })
}
vectors.each do |hex, obj|
  bytes = [hex].pack('H*')
  abort 'CBOR mismatch' unless codec.encode(obj) == bytes && codec.decode(bytes) == obj
end
abort 'Binary lost' unless codec.decode("\x41a".b).encoding == Encoding::BINARY
abort 'Text lost' unless codec.decode("\x61a".b).encoding == Encoding::UTF_8
['', '18', '1b01', '5bffffffffffffffff', '9bffffffffffffffff',
 '61ff', 'a2616100616101', '0000', 'ff', '81' * 130 + '00'].each do |hex|
  codec.decode([hex].pack('H*'))
  abort "Expected malformed CBOR rejection for #{hex}"
rescue IcAgent::CBOR::MalformedFormatError
  next
end
puts "PASS: #{vectors.size} CBOR vectors, byte/text distinction and malformed inputs"

[codec::Tagged.new(-1, nil), codec::Tagged.new('1', nil), { a: 1, 'a' => 2 }].each do |value|
  codec.encode(value)
  abort 'Expected invalid CBOR input to fail'
rescue ArgumentError
  next
end
puts 'PASS: invalid tags and duplicate encoded keys rejected'

streaming = ['bf616101ff'].pack('H*')
abort 'Streaming map' unless codec.decode(streaming) == { 'a' => 1 }
%w[bf616101616102ff bf616101].each do |hex|
  begin
    codec.decode([hex].pack('H*'))
    abort 'Invalid streaming map accepted'
  rescue IcAgent::CBOR::MalformedFormatError
    next
  end
end
