# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
ledger = IcAgent::Standards::Ledger.new(agent, 'ryjl3-tyaaa-aaaaa-aaaba-cai')
begin
  ledger.sync_verified({ 'network' => 'other' }, network: 'ic', storage: :temporary_file) { raise 'unverified' }
  raise 'invalid network accepted'
rescue IcAgent::VerificationError
  # A mismatched checkpoint must be reconciled before synchronization.
end

puts 'PASS ledger spool'
