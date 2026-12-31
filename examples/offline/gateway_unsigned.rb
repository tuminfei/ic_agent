# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'), nil, 240, IcAgent::IC_ROOT_KEY,
                           verify_query_signatures: false)
begin
  IcAgent::HttpGateway.new(agent, canister_id: 'rrkah-fqaaa-aaaaa-aaaaq-cai')
  raise 'missing query authentication'
rescue ArgumentError
  # Supply a verified reader instead.
end

puts 'PASS gateway unsigned'
