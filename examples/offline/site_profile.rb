# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
inventory = IcAgent::CertifiedAssets::Inventory.new(agent, canister_id: '2vxsx-fae', profile: :static_site)
begin
  inventory.entries(max_pages: 0)
  raise 'invalid page budget'
rescue ArgumentError
  # The page limit is checked before any request.
end

puts 'PASS site profile'
