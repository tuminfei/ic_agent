# frozen_string_literal: true

require_relative '../public_fixture'

request = PublicFixture.catalog.exchange_rate_request(base: 'ICP', quote: 'USD', max_cycles: 100)
raise unless request.method_name == 'get_exchange_rate' && request.max_cycles == 100

puts 'PASS bounded exchange-rate proxy plan, no cycles spent'
