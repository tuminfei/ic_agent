# frozen_string_literal: true

require_relative '../public_fixture'

assets = PublicFixture.catalog.assets
row = assets.fetch('ckUSDT', chain_id: 1).details
token = { 'ledger_canister_id' => row['ledger'], 'ckerc20_token_symbol' => 'ckUSDT',
          'erc20_contract_address' => row['erc20_contract'] }
state = { 'supported_ckerc20_tokens' => [[token]], 'cketh_ledger_id' => [assets.fetch('ckETH').details['ledger']] }
ids = { 'ledger' => [row['ledger']], 'index' => [row['index']] }
catalog = PublicFixture.catalog(get_minter_info: state, canister_ids: [ids], icrc1_fee: 10,
                                eip_1559_transaction_price: { 'max_fee_per_gas' => 21, 'gas_limit' => 2, 'max_transaction_fee' => 42 })
bridge = catalog.bridges.for_asset(catalog.assets.fetch('ckUSDT', chain_id: 1))
plan = bridge.preview_withdrawal(amount: 10_000_000, recipient: '0x' + '1' * 40)
raise unless plan[:fee_asset] == 'ckETH' && !plan[:executable]

puts "PASS separate gas and token approvals #{plan[:steps]}"
