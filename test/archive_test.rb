# frozen_string_literal: true

require 'ic_agent'

ledger = 'ryjl3-tyaaa-aaaaa-aaaba-cai'
archive = 'rrkah-fqaaa-aaaaa-aaaaq-cai'
route = { 'callback' => [archive, 'history'], 'args' => [{ 'start' => 0, 'length' => 1 }] }
agent = Object.new
calls = []
agent.define_singleton_method(:query_raw) do |id, method, _args, _result, route_id|
  calls << [id, method, route_id]
  raise IcAgent::TransportError, 'Archive unavailable' if id == archive

  [{ 'value' => { 'log_length' => 2, 'blocks' => [{ 'id' => 1, 'block' => 1 }], 'archived_blocks' => [route] } }]
end
blocks = IcAgent::Standards::Blocks.new(agent, ledger)
yielded = []
begin
  blocks.each_block(start: 0, length: 2) { |index, _| yielded << index }
  abort 'Unavailable archive silently skipped'
rescue IcAgent::TransportError
  abort 'Out-of-order block yielded' unless yielded.empty?
  expected = [[ledger, 'icrc3_get_blocks', ledger], [archive, 'history', archive]]
  abort 'Unexpected archive retry or route' unless calls == expected
end
puts 'PASS unavailable archive surfaced without skipping or repeating a block'
