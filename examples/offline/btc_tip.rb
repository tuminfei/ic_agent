# frozen_string_literal: true

require_relative '../public_fixture'

page = { 'tip_height' => 50, 'tip_block_hash' => [1] * 32, 'utxos' => Array.new(0, 0), 'next_page' => Array.new(0, 0) }
bitcoin = PublicFixture.catalog(bitcoin_get_utxos_query: page).bitcoin(network: :mainnet)
snapshot = bitcoin.snapshot(address: '1BoatSLRHtKNngkdXEeobR76b53LETtpyT')
raise unless snapshot[:height] == 50 && snapshot.frozen?

puts 'PASS btc tip'
