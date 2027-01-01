# frozen_string_literal: true

require_relative '../public_fixture'

pool = IcAgent::PersistentTransport.new('https://ic0.app', max_response_bytes: 65_536, size: 2)
begin
  client = IcAgent::Client.new(transport: pool, read_retries: 1)
  raise unless client.is_a?(IcAgent::Client)
ensure
  pool.close
end

puts 'PASS bounded pool'
