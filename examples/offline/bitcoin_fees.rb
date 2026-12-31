# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.bitcoin_fees_request(max_cycles: 100)
raise unless plan.method_name == 'bitcoin_get_current_fee_percentiles'

puts 'PASS bitcoin fees'
