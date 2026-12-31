# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.evm_receipt_request(hash: '0x' + 'a' * 64, max_cycles: 50)
raise unless plan.method_name == 'eth_getTransactionReceipt'

puts 'PASS evm receipt'
