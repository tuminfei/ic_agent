# frozen_string_literal: true

require 'ic_agent'
require 'tmpdir'
port = Integer(ARGV.fetch(0))
abort unless port.between?(1, 65_535)
client = IcAgent::Client.new("http://127.0.0.1:#{port}")
status = IcAgent::CBOR.decode(client.status)
status = status.value if status.is_a?(IcAgent::CBOR::Tagged)
root = status.fetch('root_key')
abort if root == IcAgent::IC_ROOT_KEY
agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, nil, 240, root)
id, profile, digest = ARGV.drop(1)
raise unless IcAgent::SystemState.canister_module_hash(agent, id) == digest
did = IcAgent::SystemState.canister_metadata(agent, id, 'candid:service')
puts "#{profile} DID #{did && Digest::SHA256.hexdigest(did)}"
raise unless IcAgent::CertifiedAssets::Inventory.profile_for(did) == profile.to_sym
inventory = IcAgent::CertifiedAssets::Inventory.discover(agent, canister_id: id, module_sha256: digest)
puts inventory.version.inspect
raise unless inventory.entries.any? { |e| e['key'] == '/probe.txt' }
if profile == 'static_site'
  raise unless inventory.redirects.empty?
  gateway = IcAgent::HttpGateway.new(agent, canister_id: id)
  raise unless gateway.download_site('/probe.txt') == 'hello'
  io = StringIO.new
  raise unless gateway.download_to('/parts.txt', io: io, max_calls: 2) == 5 && io.string == 'hello'
  file_output = StringIO.new
  raise unless gateway.download_to("/parts.txt", io: file_output, storage: :tempfile, max_calls: 2) == 5 && file_output.string == "hello"
end
Dir.mktmpdir do |dir|
  keys = profile == 'legacy' ? ['/probe.txt'] : ['/parts.txt', '/probe.txt']
  manifest = keys.to_h { |key| [key, Digest::SHA256.hexdigest('hello')] }
  File.binwrite(File.join(dir, 'probe.txt'), 'changed')
  plan = inventory.plan_sync(dir, manifest: manifest)
  raise unless plan.updated == ['/probe.txt'] && plan.removed == keys - ['/probe.txt']
end
puts "PASS #{profile}"
