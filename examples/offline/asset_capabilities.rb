# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(icrc1_supported_standards: [{ 'name' => 'ICRC-1' }])
asset = catalog.assets.fetch('ckUSDT', chain_id: 1)
raise unless asset.capabilities.fetch(:standards) == ['ICRC-1']

puts 'PASS asset capabilities'
