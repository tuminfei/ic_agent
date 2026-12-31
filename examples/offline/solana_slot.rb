# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.solana_slot_request(max_cycles: 10)
raise unless plan.method_name == 'getSlot' && plan.arguments.start_with?('DIDL')

puts 'PASS solana slot'
