# frozen_string_literal: true

require_relative '../public_fixture'

rpc = PublicFixture.catalog.rpc.fetch(:evm)
raise unless rpc.fetch('methods').fetch('eth_getLogs') == 'application_proxy'

# Simulate outcomes returned by your own application canister.
def read_logs(config)
  cycles, results, limit, elapsed = config.values_at(:cycles, :results, :limit, :elapsed)
  return :insufficient_cycles if cycles < 100
  return :timeout if elapsed >= 3
  return :inconsistent unless results.uniq.size == 1
  return :limit if results.first.size > limit

  results.first
end

args = { cycles: 100, results: [[1], [1]], limit: 1, elapsed: 1 }
raise unless read_logs(args) == [1]
{ insufficient_cycles: { cycles: 0 }, timeout: { elapsed: 3 },
  inconsistent: { results: [[1], [2]] }, limit: { limit: 0 } }.each do |expected, change|
  raise unless read_logs(args.merge(change)) == expected
end

puts 'PASS mock RPC proxy policies'
