# frozen_string_literal: true

require_relative '../public_fixture'

id = PublicFixture.catalog.assets.fetch('ckETH').details.fetch('ledger')
price = { 'max_fee_per_gas' => 20, 'gas_limit' => 21_000, 'max_transaction_fee' => 420_000 }
catalog = PublicFixture.catalog(get_minter_info: { 'cketh_ledger_id' => [id] },
                                eip_1559_transaction_price: price, icrc1_fee: 10)
bridge = catalog.bridges.for_asset(catalog.assets.fetch('ckETH'))
plan = bridge.preview_withdrawal(amount: 1_000_000, recipient: '0x' + '1' * 40)
raise unless !plan[:executable] && plan[:estimated_bridge_fee] == 420_000

puts 'PASS gas estimate in wei, ledger fee separate'
