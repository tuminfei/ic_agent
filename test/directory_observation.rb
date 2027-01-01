# frozen_string_literal: true

# Advisory comparison of a separately downloaded official directory.
# Do not update a route, authorize an operation or fetch a listed URL.
require 'json'
require 'digest'

html = File.binread(ARGV.fetch(0), (2 << 20) + 1)
abort 'Unexpected directory size' unless html.bytesize.between?(1, 2 << 20)
catalog = JSON.parse(File.read(File.expand_path('../docs/protocol/public-canisters-1.9.json', __dir__)))
categories = catalog.fetch('categories')
tables = html.scan(%r{<table\b[^>]*>.*?</table>}mi).map do |table|
  table.scan(%r{<tr\b[^>]*>.*?</tr>}mi).map { |row| row.gsub(/<[^>]*>/, ' ').split }
end
assets = categories.fetch('assets')
rows = tables.flatten(1)
check = assets.fetch('ckerc20').to_h do |asset|
  name, ledger, contract = asset.values_at('symbol', 'ledger', 'erc20_contract')
  found = rows.select { |row| row.first == name }
  [name, found.empty? ? 'unlisted' : (found == [[name, ledger, contract]] ? 'matched' : 'review')]
end
chains = assets.fetch('chain_key').to_h do |asset|
  minter = categories.fetch('bridges').fetch(asset.fetch('bridge')).fetch('minter')
  expected = [['Ledger', asset.fetch('ledger')], ['Index', asset.fetch('index')], ['Minter', minter]]
  roles = expected.map(&:first)
  relevant = tables.select { |table| table.include?(expected.first) }
  matched = relevant.one? && relevant.first.select { |row| roles.include?(row.first) }.sort == expected.sort
  [asset.fetch('symbol'), matched ? 'matched' : 'review']
end
extra = rows.filter_map { |name, _, contract| name if contract&.match?(/\A0x[0-9a-f]{40}\z/i) && !check.key?(name) }
sepolia, extra = extra.partition { |name| name.start_with?('ckSepolia') }
puts JSON.pretty_generate(source: 'https://docs.internetcomputer.org/references/chain-key-canister-ids/',
                          sha256: Digest::SHA256.hexdigest(html), ckerc20: check, chain_key: chains, test_symbols: sepolia, extra: extra)
exit 1 unless (check.values + chains.values).all? { |result| result == 'matched' } && extra.empty?
