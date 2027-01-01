# frozen_string_literal: true

require 'json'
require 'tempfile'
require 'open3'

# Synthetic HTML using the pinned catalog. No network or live routing.
catalog = JSON.parse(File.read(File.expand_path('../docs/protocol/public-canisters-1.9.json', __dir__)))
categories = catalog.fetch('categories')
assets = categories.fetch('assets')
tokens = assets.fetch('ckerc20').map { |asset| asset.values_at('symbol', 'ledger', 'erc20_contract') }
tables = assets.fetch('chain_key').map do |asset|
  minter = categories.fetch('bridges').fetch(asset.fetch('bridge')).fetch('minter')
  [['Ledger', asset.fetch('ledger')], ['Index', asset.fetch('index')], ['Minter', minter]]
end
[nil, ['Ledger', 'conflict'], tables.first.last].each do |extra|
  rows = tables.map(&:dup)
  rows.first << extra if extra
  Tempfile.create('directory') do |file|
    (rows + [tokens]).each do |table|
      file.puts '<table>'
      table.each { |row| file.puts "<tr><td>#{row.join('</td><td>')}</td></tr>" }
      file.puts '</table>'
    end
    file.flush
    output, status = Open3.capture2(RbConfig.ruby, File.expand_path('directory_observation.rb', __dir__), file.path)
    result = JSON.parse(output).fetch('chain_key').fetch(assets.fetch('chain_key').first.fetch('symbol'))
    abort 'Directory ambiguity check failed' unless status.exitstatus == (extra ? 1 : 0) && result == (extra ? 'review' : 'matched')
  end
end
puts 'PASS directory role uniqueness'
