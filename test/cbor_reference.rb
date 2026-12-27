# frozen_string_literal: true

# Only the isolated Ruby 3.4 reference image installs the old extension.
require 'cbor'
require_relative '../lib/ic_agent/cbor'

samples = [
  { content: { 'request_type' => 'query', 'canister_id' => ''.b,
               'method_name' => 'name', 'arg' => "DIDL\x00\x00".b,
               'sender' => "\x04".b, 'ingress_expiry' => 1_700_000_300_000_000_000 },
    sender_pubkey: nil, sender_sig: nil },
  { 'status' => 'replied', 'reply' => { 'arg' => "\x00\x80\xff".b } },
  { 'tree' => [1, [0], [2, 'time'.b, [3, '*'.b]]] },
  [0, 23, 24, 255, 256, 65_535, 65_536, 2**32, 2**64 - 1, '互联网', false, true, nil]
]
samples.each do |sample|
  reference = CBOR.encode(sample)
  abort 'Wire bytes differ' unless reference == IcAgent::CBOR.encode(sample)
  response = "\xd9\xd9\xf7".b + reference
  legacy = CBOR.decode(response)
  current = IcAgent::CBOR.decode(response)
  abort 'Tag or value differs' unless legacy.values == current.values
  abort 'Round trip differs' unless IcAgent::CBOR.encode(current) == response
end
puts "PASS: #{samples.length} native CBOR differential cases"
