# frozen_string_literal: true

# Independent fixture checks only. Full SDK replay lives in spec/compatibility.
require 'json'
require 'zlib'
require_relative '../lib/ic_agent/certificate'

root = File.expand_path('..', __dir__)
fixture = JSON.parse(File.read(File.join(root, 'spec/fixtures/legacy/0.2.1.json')))
abort 'expiry mismatch' unless (fixture.fetch('clock_seconds') + 300) * 10**9 == fixture.fetch('expiry_ns')
fixture.fetch('principals').each do |name, hex|
  bytes = [hex].pack('H*')
  bits = ([Zlib.crc32(bytes)].pack('N') + bytes).unpack1('B*')
  encoded = bits.scan(/.{1,5}/).map { |s| 'abcdefghijklmnopqrstuvwxyz234567'[s.ljust(5, '0').to_i(2)] }.join
  abort 'principal mismatch' unless encoded.scan(/.{1,5}/).join('-') == name
end
fixture.fetch('candid').each do |type, value, hex|
  # Only the three fixed short inputs in the original specs.
  payload = { 'null' => '7f', 'text' => '7108544553545f535452', 'nat' => '7d0a' }.fetch(type)
  abort 'value mismatch' unless { 'null' => nil, 'text' => 'TEST_STR', 'nat' => 10 }.fetch(type) == value
  abort 'Candid bytes mismatch' unless hex == '4449444c0001' + payload
end
state = fixture.fetch('state')
leaf = [state.fetch('leaf_hex')].pack('H*')
cert = Struct.new(:value).new({ 'tree' => [2, 'time', [3, leaf]] })
abort 'state mismatch' unless IcAgent::Certificate.lookup(state.fetch('path'), cert).bytes == [state.fetch('value')]
abort 'missing path' unless IcAgent::Certificate.lookup(['absent'], cert).nil?
puts 'PASS: fixture consistency and Certificate.lookup (not full SDK replay)'
