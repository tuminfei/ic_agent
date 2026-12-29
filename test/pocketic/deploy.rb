# frozen_string_literal: true

require 'tempfile'

module DeployCheck
  def self.run(agent, id, args, subnet, options)
    deployment = IcAgent::Deployment.new(agent, id)
    path = File.join(__dir__, 'counter.wasm')
    audit = []
    %i[install upgrade].each do |mode|
      result = deployment.execute(deployment.plan(path, mode: mode, persistence: mode == :upgrade ? :keep : nil)) do |method, sender, route, request|
        abort 'Bad receipt' unless sender == agent.get_principal.to_str && route == id && request.bytesize == 32

        audit << method
      end
      abort 'Bad module hash' unless result.module_hash == Digest::SHA256.file(path).hexdigest
    end
    abort 'Stored chunk not reused' unless audit.count(:upload_chunk) == 1
    abort 'Incorrect counter' unless agent.query_raw(id, 'get', args).first.fetch('value').zero?
    snapshots(agent, id, args, path)
    # Separate target avoids the replica's per-canister install rate limit.
    service = IcAgent::Standards::Management.new(agent)
    second = service.call('provisional_create_canister_with_cycles', options, subnet: subnet).fetch('canister_id')
    target = { 'canister_id' => second }
    service.call('install_code', target.merge('wasm_module' => File.binread(path).bytes, 'arg' => [],
                                              'mode' => { 'install' => nil }, 'sender_canister_version' => []))
    large_upgrade(agent, IcAgent::Deployment.new(agent, second, store: id), second, path)
    service.call('stop_canister', target)
    service.call('delete_canister', target)
    puts 'PASS PocketIC chunk install, upgrade, reuse, receipts and certified module hash'
  end

  def self.large_upgrade(agent, deployment, id, path)
    # A custom section creates two identical full chunks and a trailing partial chunk.
    Tempfile.create('counter') do |file|
      file.binmode
      file.write(File.binread(path))
      file.write([0].pack('C') + LEB128.encode_unsigned(3 << 20).string.b)
      3.times { file.write([0].pack('C') * (1 << 20)) }
      file.flush
      plan = deployment.plan(file.path, mode: :upgrade, persistence: :keep)
      abort 'Expected duplicate chunks' unless plan.hashes.size == 4 && plan.hashes.uniq.size == 3

      original = agent.client.method(:submit)
      installs = 0
      agent.client.define_singleton_method(:submit) do |route, rid, body|
        response = original.call(route, rid, body)
        content = IcAgent::CBOR.decode(body)
        content = content.value if content.is_a?(IcAgent::CBOR::Tagged)
        if content.dig('content', 'method_name') == 'install_chunked_code'
          installs += 1
          raise IcAgent::TransportError, 'Simulated lost install reply'
        end
        response
      end
      steps = []
      begin
        deployment.execute(plan) { |method, _, route, rid| steps << [method, route, rid] }
        abort 'Missing simulated loss'
      rescue IcAgent::UnknownOutcomeError => e
        abort 'Wrong lost receipt' unless steps.last == [:install_chunked_code, id, e.request_id]
        agent.resume_update(id, e.request_id, []).wait
      ensure
        agent.client.singleton_class.remove_method(:submit)
      end
      abort 'Duplicate upload or install' unless steps.count { |step| step.first == :upload_chunk } == 3 && installs == 1
      abort 'Wrong installed hash' unless IcAgent::SystemState.canister_module_hash(agent, id) == plan.module_hash.unpack1('H*')
      puts 'PASS PocketIC four chunks, three uploads, one lost install reply recovered by ID'
    end
  end

  def self.snapshots(agent, id, args, path)
    service = IcAgent::Standards::Management.new(agent)
    target = { 'canister_id' => id }
    stop = lambda do
      service.call('stop_canister', target)
      abort 'Expected stopped' unless service.call('canister_status', target).dig('status')&.key?('stopped')
    end
    stop.call
    first = service.take_canister_snapshot(id).wait.dig(0, 'value', 'id')
    snapshot = service.take_canister_snapshot(id, replace: first).wait.dig(0, 'value', 'id')
    list = -> { service.list_canister_snapshots(id).wait.dig(0, 'value').map { |s| s.fetch('id') } }
    abort 'Expected replacement' unless list.call == [snapshot]
    service.call('start_canister', target)
    abort 'Write failed' unless agent.update_raw(id, 'increment', args).first['value'] == 1
    stop.call
    service.call('uninstall_code', target.merge('sender_canister_version' => []))
    abort 'Expected no module' if IcAgent::SystemState.canister_module_hash(agent, id)
    service.load_canister_snapshot(id, snapshot).wait
    abort 'Unexpected start' unless service.call('canister_status', target).fetch('status').key?('stopped')
    abort 'Code not restored' unless IcAgent::SystemState.canister_module_hash(agent, id) == Digest::SHA256.file(path).hexdigest
    service.call('start_canister', target)
    abort 'State not restored' unless agent.query_raw(id, 'get', args).first.fetch('value').zero?
    service.delete_canister_snapshot(id, snapshot).wait
    abort 'Snapshot remains' unless list.call.empty?
    puts 'PASS PocketIC snapshot replace, list, restore code and state, explicit start and delete'
  end
end
