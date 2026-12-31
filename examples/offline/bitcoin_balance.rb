# frozen_string_literal: true

require_relative '../public_fixture'

client = PublicFixture.catalog(bitcoin_get_balance_query: 123).bitcoin(network: :mainnet)
sats = client.balance(address: '1BoatSLRHtKNngkdXEeobR76b53LETtpyT', min_confirmations: 6)
raise unless sats == 123

puts 'PASS bitcoin balance'
