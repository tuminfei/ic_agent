# frozen_string_literal: true

require_relative '../public_fixture'

sepolia = IcAgent::PublicCanisters.test_deployment(:ethereum_sepolia)
bitcoin = IcAgent::PublicCanisters.test_deployment(:bitcoin_testnet4)
raise unless sepolia.fetch('chain_id') == 11_155_111
raise if sepolia.fetch('ledger') == bitcoin.fetch('ledger')

puts 'PASS test chains'
