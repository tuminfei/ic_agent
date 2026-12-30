# frozen_string_literal: true

require_relative 'local'

agent, id = LocalExample.connect
ledger = IcAgent::Standards::Ledger.new(agent, id)
rows = ledger.certified_blocks(count: 2, requests: 4)
raise 'Expected verified blocks' unless rows.map(&:first) == [0, 1] && rows.last.last.frozen?

puts 'PASS signed ledger tip and two loopback archives'
