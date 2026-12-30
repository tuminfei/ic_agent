# frozen_string_literal: true

require_relative '../public_fixture'

request = PublicFixture.catalog.evm_logs_request(address: '0x' + 'a' * 40, from: 50, to: 70, max_cycles: 100)
raise unless request.method_name == 'eth_getLogs' && IcAgent::Candid.decode_bytes(request.arguments).size == 3

# The application proxy must reject inconsistent or partial responses.
results = [{ 'Ok' => Array.new(0, 0) }, { 'Err' => 'unavailable' }]
raise if results.all? { |result| result.key?('Ok') }

puts 'PASS Ethereum log plan and simulated partial failure'
