# frozen_string_literal: true

require 'ic_agent'

port = Integer(ARGV.fetch(0))
abort 'Invalid port' unless port.between?(1, 65_535)
id = ARGV.fetch(1)
client = IcAgent::Client.new("http://127.0.0.1:#{port}")
status = IcAgent::CBOR.decode(client.status)
status = status.value if status.is_a?(IcAgent::CBOR::Tagged)
root = status.fetch('root_key')
abort 'Expected a disposable root' if root == IcAgent::IC_ROOT_KEY
agent = IcAgent::Agent.new(IcAgent::Identity.new, client, nil, 240, root)
args = IcAgent::Candid.encode([])
get = -> { agent.query_raw(id, 'get', args).first.fetch('value') }
abort 'Fresh instance expected' unless get.call.zero?
abort 'Incorrect reply' unless agent.update_raw(id, 'increment', args).first.fetch('value') == 1
abort 'Counter state mismatch' unless get.call == 1
begin
  agent.update_raw(id, 'reject', args)
  abort 'Expected a rejected update'
rescue IcAgent::RejectError => e
  abort 'Invalid rejection' unless e.source == :certified && e.reject_code.is_a?(Integer)
end
puts 'PASS PocketIC Counter 0 -> 1, signed queries and certified rejection'
