# frozen_string_literal: true

require_relative '../public_fixture'

before = { height: 5, hash: [1] * 32, address: 'example', confirmations: 6, network: :mainnet, outputs: Array.new(0, 0) }
after = before.merge(hash: [2] * 32)
delta = IcAgent::PublicCanisters::Bitcoin.changes(before, after)
raise unless delta[:reorg_detected]

puts 'PASS btc reorg'
