# frozen_string_literal: true

require_relative '../public_fixture'

directory = PublicFixture.catalog(icrc1_supported_standards: [{ 'name' => 'ICRC-1', 'url' => 'https://example.org' }])
standards = directory.assets.fetch('ckBTC').supported_standards
raise unless standards.map { |entry| entry.fetch('name') }.include?('ICRC-1')

puts 'PASS ledger standards'
