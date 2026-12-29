# frozen_string_literal: true

require_relative '../public_fixture'

fees = { 'minter_fee' => 12, 'bitcoin_fee' => 34 }
catalog = PublicFixture.catalog(get_minter_info: {}, estimate_withdrawal_fee: fees, icrc1_fee: 10)
bridge = catalog.bridges.for_asset(catalog.assets.fetch('ckBTC'))
preview = bridge.preview_withdrawal(amount: 100_000, recipient: 'synthetic-recipient')
raise if preview[:executable]

puts "PASS estimated fees #{preview[:fees]} plus ledger fee #{preview[:ledger_fee]}"
