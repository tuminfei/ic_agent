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
identity = ENV['IC_P256'] == '1' ? IcAgent::Identity.new('', 'p256') : IcAgent::Identity.new
agent = IcAgent::Agent.new(identity, client, nil, 240, root)
if ENV['IC_TYPED_PROFILE']
  require_relative 'typed_profile'
  TypedProfile.run(port, root, id)
  exit
end
if ENV['IC_SUBNETS'] == '1'
  info = IcAgent::SystemState.subnet_for_canister(agent, id)
  abort 'Wrong subnet' unless info.id == ARGV.fetch(2)
  other = IcAgent::SystemState.subnet_info(agent, ARGV.fetch(3))
  abort 'Expected distinct subnets' unless other.id != info.id && other.public_key != info.public_key
  directory = IcAgent::SystemState.subnets(agent)
  abort 'Incomplete directory' unless directory.sort == ARGV.drop(2).sort
  abort 'Incorrect type' unless IcAgent::SystemState.subnet_type(agent, info.id) == 'application'
  puts 'PASS certified multi-subnet routing and directory'
end
args = IcAgent::Candid.encode([])
get = -> { agent.query_raw(id, 'get', args).first.fetch('value') }
abort 'Fresh instance expected' unless get.call.zero?
binary = agent.query_bytes(id, 'get', [args].pack('H*'), timeout: 30)
abort 'Invalid binary query' unless IcAgent::Candid.decode_bytes(binary).first.fetch('value').zero?
if ENV['IC_CLI_BIN']
  require 'open3'
  require 'tmpdir'
  Dir.mktmpdir do |home|
    result, status = Open3.capture2({ 'HOME' => home, 'DO_NOT_TRACK' => '1' }, ENV.fetch('IC_CLI_BIN'), 'canister', 'call', id, 'get', '()',
                                    '--query', '--identity', 'anonymous', '--candid', File.join(__dir__, 'counter.did'),
                                    '--network', "http://127.0.0.1:#{port}", '--root-key', root.unpack1('H*'),
                                    '--output', 'hex', chdir: home)
    abort 'ICP CLI counter mismatch' unless status.success? && result.strip == binary.unpack1('H*')

    puts 'PASS ICP CLI and Ruby returned identical Candid bytes'
  end
end
if ENV['IC_AGENT_RECOVERY'] == '1'
  require_relative "async"
  AsyncCheck.run(agent, id, args)
  signed = agent.sign_query(id, 'get', [args].pack('H*'))
  receiver = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, nil, 240, root)
  result = receiver.query_signed(signed.to_bytes, canister_id: id, method_name: 'get', sender: identity.sender.to_str,
                                                  argument_hash: Digest::SHA256.digest([args].pack('H*')),
                                                  request_id: signed.request_id)
  abort 'Signed result changed' unless result == binary
  puts 'PASS offline signed query and authenticated reply'
  # Drop the response locally after the real gateway accepted the update.
  drops = 0
  original = client.method(:submit)
  client.define_singleton_method(:submit) do |*arguments|
    drops += 1
    original.call(*arguments)
    raise IcAgent::TransportError, 'Simulated response loss'
  end
  begin
    agent.update_bytes(id, 'increment', [args].pack('H*'))
    abort 'Missing unknown outcome'
  rescue IcAgent::UnknownOutcomeError => e
    receipt = agent.resume_update(id, e.request_id, bytes: true)
    2.times { abort 'Recovery failed' unless IcAgent::Candid.decode_bytes(receipt.wait).first.fetch('value') == 1 }
    abort 'Duplicate submission' unless drops == 1
    puts 'PASS simulated response loss, original ID recovered, one PocketIC submission'
  ensure
    client.singleton_class.remove_method(:submit)
  end
elsif ENV['IC_DURABLE'] == '1'
  require 'tmpdir'
  Dir.mktmpdir do |dir|
    key = SecureRandom.random_bytes(32)
    IO.popen([RbConfig.ruby, File.join(__dir__, 'recover_process.rb'), port.to_s, id, dir], 'wb') do |pipe|
      pipe.write([identity.privkey].pack('H*') + key + root)
    end
    abort 'Wrong exit status' unless $?.exitstatus == 42
    store = IcAgent::FileRecovery.new(directory: dir, operation: 'inc', network: 'pic', key: key)
    actor = IcAgent::Actor.new(agent, id, File.read(File.join(__dir__, 'counter.did')))
    store.reconcile(actor, :increment, clear: true) { |receipt| abort unless receipt.wait == [1] }
    puts 'PASS cross-process recovery after accepted update'
  end
elsif ENV['IC_AGENT_CONCURRENCY'] == '1'
  require_relative 'concurrency'
  agent.nonce_factory = -> { Random.bytes(16) }
  receipt = agent.submit_update(id, 'increment', args)
  2.times { abort 'Incorrect receipt' unless receipt.wait.first.fetch('value') == 1 }
  if ENV['IC_PROFILE']
    require_relative 'profile'
    CounterProfile.run(port, agent, id, args)
  else
    CounterConcurrency.run(port, agent, id, args)
  end
else
  abort 'Incorrect reply' unless agent.update_raw(id, 'increment', args).first.fetch('value') == 1
end
abort 'Counter state mismatch' unless get.call == 1
begin
  agent.update_raw(id, 'reject', args)
  abort 'Expected a rejected update'
rescue IcAgent::RejectError => e
  abort 'Invalid rejection' unless e.source == :certified && e.reject_code.is_a?(Integer)
end
puts 'PASS PocketIC Counter 0 -> 1, signed queries and certified rejection'

service = IcAgent::Standards::Management.new(agent)
options = %w[amount settings specified_id sender_canister_version].to_h { |key| [key, []] }
created = service.call('provisional_create_canister_with_cycles', options, subnet: ARGV.fetch(2))
target = { 'canister_id' => created.fetch('canister_id') }
abort 'Not running' unless service.call('canister_status', target).fetch('status').key?('running')
if ENV['IC_MANAGEMENT_READS'] == '1'
  managed = target.fetch('canister_id')
  created_at = IcAgent::SystemState.canister_creation_timestamp(agent, managed)
  abort 'Missing creation time' unless created_at.is_a?(Integer) && created_at.positive?
  abort 'Unexpected deployment' unless IcAgent::SystemState.last_install_timestamp(agent, managed).nil?
  abort 'Missing install time' unless IcAgent::SystemState.last_install_timestamp(agent, id).is_a?(Integer)
  puts 'PASS certified creation and installation timestamps'
  abort 'Missing metrics' unless service.canister_metrics(managed).key?('cycles_consumed')
  abort 'Unexpected logs' unless service.fetch_canister_logs(managed, by_idx: 0...10).empty?
  puts 'PASS managed metrics and log query'
end
if ENV['IC_UPLOAD_PROFILE'] == '1'
  require_relative 'upload_profile'
  agent.nonce_factory = -> { Random.bytes(16) }
  UploadProfile.run(agent, target.fetch('canister_id'))
end
if ENV['IC_DEPLOY'] == '1'
  require_relative 'deploy'
  DeployCheck.cancel_check(agent, target.fetch('canister_id'), port)
  DeployCheck.run(agent, target.fetch('canister_id'), args, ARGV.fetch(2), options)
end
other = IcAgent::Agent.new(IcAgent::Identity.new, client, nil, 240, root)
begin
  IcAgent::Standards::Management.new(other).call('stop_canister', target)
  abort 'Unauthorized stop succeeded'
rescue IcAgent::RejectError => e
  abort 'Missing controller rejection' unless e.reject_code.is_a?(Integer)
end
abort 'Unauthorized caller changed state' unless service.call('canister_status', target).fetch('status').key?('running')
puts 'PASS PocketIC unauthorized controller rejected without state change'
service.call('stop_canister', target)
abort 'Not stopped' unless service.call('canister_status', target).fetch('status').key?('stopped')
service.call('delete_canister', target)
puts 'PASS PocketIC Management create/status/stop/delete'

if ENV['IC_AGENT_RECOVERY'] == '1'
  require_relative 'signed_update'
  SignedUpdateCheck.run(agent, receiver, id, [args].pack('H*'), port, root)
  abort 'Duplicate increment' unless get.call == 2
end

if ENV['IC_AGENT_RECOVERY'] == '1'
  actor = IcAgent::Actor.new(agent, id, File.read(File.join(__dir__, 'counter.did')))
  pool = IcAgent::QueryPool.new(concurrency: 2)
  begin
    agent.nonce_factory = -> { Random.bytes(16) }
    receipt = actor.submit_update(:increment)
    abort 'Typed result mismatch' unless receipt.wait_async(pool: pool).value == [3]
    abort 'Typed recovery failed' unless actor.resume_update(:increment, request_id: receipt.request_id).wait == [3]
    abort 'Batch mismatch' unless actor.query_many([[:get], [:get]], pool: pool).map(&:value) == [[3], [3]]
    puts 'PASS typed receipt, recovery and batch'
  ensure
    abort 'Pool shutdown failed' unless pool.close
  end
end
