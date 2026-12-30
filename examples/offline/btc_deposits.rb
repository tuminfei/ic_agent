# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(get_known_utxos: [], get_deposit_fee: 40)
bridge = catalog.bridges.for_asset(catalog.assets.fetch('ckBTC'))
raise unless bridge.known_utxos(PublicFixture.account).empty? && bridge.deposit_fee == 40

puts 'PASS known UTXOs and fee query, no deposit update'
