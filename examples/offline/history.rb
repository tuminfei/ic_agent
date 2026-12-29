# frozen_string_literal: true

require_relative '../public_fixture'

ledger = PublicFixture.catalog.assets.fetch('ICP').details.fetch('ledger')
page = { 'Ok' => { 'balance' => 100, 'oldest_tx_id' => [7], 'transactions' => [{ 'id' => 7 }] } }
index = PublicFixture.catalog(ledger_id: ledger, get_account_transactions: page).assets.fetch('ICP').index
ids = index.each_transaction(PublicFixture.account, max_pages: 1).map { |tx| tx.fetch('id') }
raise unless ids == [7]

puts 'PASS Index history for display only'
