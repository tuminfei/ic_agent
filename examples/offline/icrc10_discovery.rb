# frozen_string_literal: true

require_relative '../public_fixture'

reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1'))
def reader.query_raw(_id, method, _arg, _types = nil, _route = nil, timeout: nil, cancelled: nil)
  raise unless method == 'icrc10_supported_standards'
  [{ 'value' => [{ 'name' => 'ICRC-10', 'url' => 'https://example.org/spec' }] }]
end
raise unless IcAgent::Standards.discover(reader, 'aaaaa-aa').first['name'] == 'ICRC-10'

puts 'PASS icrc10 discovery'
