# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.evm_block_request(number: 10_000, max_cycles: 100)
raise unless plan.method_name == 'eth_getBlockByNumber'

puts 'PASS evm block'
