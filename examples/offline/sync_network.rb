# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
ledger = IcAgent::Standards::Ledger.new(agent, 'ryjl3-tyaaa-aaaaa-aaaba-cai')
begin
  ledger.sync_verified({ 'network' => 'staging' }, network: 'ic') { raise 'unexpected block' }
  raise 'invalid position accepted'
rescue IcAgent::VerificationError
  # Quarantine the saved position and reconcile before retrying.
end

puts 'PASS sync network'
