# frozen_string_literal: true

require_relative '../public_fixture'

asset = PublicFixture.catalog.assets.fetch('ckUSDT', chain_id: 1)
details = asset.details
raise unless details.fetch('chain_id') == 1 && details.fetch('erc20_contract').size == 42
raise if details.fetch('index') == details.fetch('ledger')

puts 'PASS erc20 binding'
