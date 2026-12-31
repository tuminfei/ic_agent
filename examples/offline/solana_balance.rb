# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.solana_balance_request(address: '1' * 32, max_cycles: 50)
raise unless plan.method_name == 'getBalance'

puts 'PASS solana balance'
