# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog
btc = catalog.assets.fetch('ckBTC')
wrapped = catalog.assets.fetch('ckWBTC', chain_id: 1)
raise if catalog.bridges.for_asset(btc).minter_id == catalog.bridges.for_asset(wrapped).minter_id

puts "PASS #{catalog.assets.symbols.join(', ')}"
