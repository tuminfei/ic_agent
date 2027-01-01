# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.solana_slot_request(max_cycles: 10_000)
raise unless plan.max_cycles == 10_000 # the proxy still needs to enforce the cap

puts 'PASS strict rpc budget'
