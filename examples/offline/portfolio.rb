# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(icrc1_balance_of: 15)
positions = %w[ckBTC ckETH ckUSDC].to_h do |symbol|
  asset = catalog.assets.fetch(symbol, chain_id: symbol == 'ckUSDC' ? 1 : nil)
  [asset.details.fetch('ledger'), asset.ledger.balance_of(PublicFixture.account)]
end
raise unless positions.size == 3 && positions.values == [15, 15, 15]

puts 'PASS portfolio keeps base units separate by ledger'
