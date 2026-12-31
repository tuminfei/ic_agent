# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.bitcoin_headers_request(from: 50, to: 60, max_cycles: 100)
raise unless plan.method_name == 'bitcoin_get_block_headers'

puts 'PASS bitcoin headers'
