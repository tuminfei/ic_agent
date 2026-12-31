# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(icrc1_balance_of: 125)
assets = %w[ICP ckBTC].map { |name| catalog.assets.fetch(name) }
rows = IcAgent::Portfolio.new(catalog).balances(account: PublicFixture.account, assets: assets)
raise unless rows.map(&:amount) == [125, 125]

puts 'PASS portfolio balances'
