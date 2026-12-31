# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(icrc1_balance_of: -1)
assets = [catalog.assets.fetch('ICP')]
rows = IcAgent::Portfolio.new(catalog).balances(account: PublicFixture.account, assets: assets, concurrency: 1)
raise unless rows.first.error == 'IcAgent::ProtocolError' && rows.first.index.zero?

puts 'PASS portfolio errors'
