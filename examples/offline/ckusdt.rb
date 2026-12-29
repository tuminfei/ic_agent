# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(icrc1_balance_of: 2_000_000, icrc1_decimals: 6)
asset = catalog.assets.fetch('ckUSDT', chain_id: 1)
units = asset.ledger.balance_of(PublicFixture.account)
raise unless units == 2 * Integer(10**asset.decimals)

puts "PASS #{units} base units"
