# frozen_string_literal: true

require 'ic_agent'

codec = IcAgent::Candid
types = codec::BaseTypes
type = types.record('title' => types.opt(types.text), 'result' => types.variant('ok' => types.blob))
value = { 'title' => ['你好'], 'result' => { 'ok' => "\x00\xff".b } }
wire = codec.encode_bytes([{ type: type, value: value }])
raise 'Unexpected record' unless codec.decode_bytes(wire, type, blob_limit: 2).first.fetch('value') == value

begin
  codec.decode_bytes(wire, type, blob_limit: 1)
  raise 'Missing blob limit'
rescue IcAgent::ValueError => e
  raise unless e.message.include?('blob limit')
end
puts 'PASS Candid round trip and blob limit'
