# frozen_string_literal: true

require_relative '../public_fixture'

assets = PublicFixture.catalog.assets
eth = assets.fetch('ckETH').details
usdt = assets.fetch('ckUSDT', chain_id: 1).details
raise if eth.fetch('ledger') == usdt.fetch('ledger')
raise unless usdt.fetch('erc20_contract').start_with?('0x')

puts 'PASS ethereum ledgers'
