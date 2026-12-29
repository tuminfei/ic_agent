# frozen_string_literal: true

require 'ic_agent'

# Fixed base-unit balances, no ledger transaction.
adapter = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
adapter.define_singleton_method(:query_raw) do |_id, method, arg, _types, _route|
  raise 'Missing Candid input' unless arg.start_with?('4449444c')

  responses = { 'icrc1_balance_of' => 2**80, 'icrc2_allowance' => { 'allowance' => 125, 'expires_at' => Array.new } }
  [{ 'value' => responses.fetch(method) }]
end

ledger = IcAgent::Standards::Ledger.new(adapter, 'aaaaa-aa')
owner = IcAgent::Standards::Account.new('2vxsx-fae')
spender = IcAgent::Standards::Account.new('aaaaa-aa')
raise 'Unexpected balance' unless ledger.balance_of(owner) == 2**80

result = ledger.allowance(owner: owner, spender: spender)
raise 'Unexpected allowance' unless result == { 'allowance' => 125, 'expires_at' => Array.new }

puts 'PASS mock balance and allowance'
