# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.evm_fee_history_request(number: 100, count: 10, percentiles: [25, 75], max_cycles: 500)
raise unless plan.method_name == 'eth_feeHistory' && plan.max_cycles == 500

puts 'PASS evm fee history'
