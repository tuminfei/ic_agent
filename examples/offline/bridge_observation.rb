# frozen_string_literal: true

require_relative '../public_fixture'

directory = PublicFixture.catalog(retrieve_btc_status_v2: { 'Pending' => nil })
bridge = directory.bridges.for_asset(directory.assets.fetch('ckBTC'))
observation = bridge.transfer_status(operation: :withdrawal, block_index: 8)
raise unless observation.fetch(:state) == 'Pending'

puts 'PASS bridge observation'
