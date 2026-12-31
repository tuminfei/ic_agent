# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.solana_account_request(address: '1' * 32, max_cycles: 10)
raise unless plan.method_name == 'getAccountInfo'

puts 'PASS solana account'
