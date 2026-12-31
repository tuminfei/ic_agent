# frozen_string_literal: true

require_relative '../public_fixture'

type = IcAgent::Candid::BaseTypes.blob
wire = IcAgent::Candid.encode_bytes([{ type: type, value: 'abc'.b }])
raise unless IcAgent::Candid.decode_bytes(wire, [type], blob_limit: 3).first['value'] == 'abc'.b

puts 'PASS blob budget'
