# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
gateway = IcAgent::HttpGateway.new(agent, canister_id: '2vxsx-fae')
begin
  gateway.download_site('/docs/', max_calls: 0)
  raise 'unbounded request'
rescue ArgumentError
  # Configure a positive total request budget for the file.
end

puts 'PASS range budget'
