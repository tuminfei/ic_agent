# frozen_string_literal: true

require_relative '../public_fixture'

require 'tmpdir'

# Simulate acceptance without sending a request.
client = IcAgent::Client.new('http://127.0.0.1')
def client.submit(*)
  IcAgent::HttpTransport::Response.new(202, {}, ''.b)
end
agent = IcAgent::Agent.new(IcAgent::Identity.new, client)
actor = IcAgent::Actor.new(agent, '2vxsx-fae', 'service : { put : (nat) -> (nat) }')
Dir.mktmpdir do |dir|
  store = IcAgent::FileRecovery.new(directory: dir, network: 'local', operation: 'order1', key: SecureRandom.random_bytes(32))
  receipt = actor.submit_update(:put, 1, recovery_store: store)
  begin
    actor.submit_update(:put, 1, recovery_store: store)
    raise 'Duplicate dispatched'
  rescue IcAgent::AgentError
    raise unless store.reconcile(actor, :put, &:request_id) == receipt.request_id
  end
end

puts 'PASS duplicate job'
