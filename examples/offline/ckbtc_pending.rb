# frozen_string_literal: true

require_relative '../public_fixture'

directory = PublicFixture.catalog(retrieve_btc_status_v2: { 'Pending' => nil })
bridge = directory.bridges.for_asset(directory.assets.fetch('ckBTC'))
raise unless bridge.withdrawal_status(42).key?('Pending')

puts 'PASS ckbtc pending'
