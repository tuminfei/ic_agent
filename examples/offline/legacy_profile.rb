# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
inventory = IcAgent::CertifiedAssets::Inventory.new(agent, canister_id: '2vxsx-fae', profile: :legacy)
begin
  inventory.redirects
  raise 'unsupported request'
rescue IcAgent::ProtocolError
  # Legacy sites have no get_redirect_rules method.
end

puts 'PASS legacy profile'
