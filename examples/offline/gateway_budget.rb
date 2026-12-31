# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
gateway = IcAgent::HttpGateway.new(agent, canister_id: 'rrkah-fqaaa-aaaaa-aaaaq-cai')
begin
  gateway.get('/index.html', max_calls: 0)
  raise 'invalid request budget accepted'
rescue ArgumentError
  # At least one query is required.
end

puts 'PASS gateway budget'
