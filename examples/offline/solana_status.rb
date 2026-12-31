# frozen_string_literal: true

require_relative '../public_fixture'

plan = PublicFixture.catalog.solana_status_request(signature: '1' * 64, max_cycles: 100)
raise unless plan.method_name == 'getSignatureStatuses'

puts 'PASS solana status'
