# frozen_string_literal: true

require_relative '../public_fixture'

page = { 'tip_height' => 25, 'tip_block_hash' => [0] * 32, 'utxos' => Array.new(0, 0), 'next_page' => Array.new(0, 0) }
btc = PublicFixture.catalog(bitcoin_get_utxos_query: page).bitcoin(network: :mainnet)
raise unless btc.utxos(address: '1BoatSLRHtKNngkdXEeobR76b53LETtpyT', max_pages: 2).empty?

puts 'PASS bitcoin utxos'
