# frozen_string_literal: true

require 'tempfile'

module DeployCheck
  def self.cancel_check(agent, id, port)
    pool = IcAgent::PersistentTransport.new("http://127.0.0.1:#{port}", size: 1)
    pooled = IcAgent::Client.new(transport: pool)
    [agent.client, pooled].each do |client|
      writer = IcAgent::Agent.new(agent.identity, client, nil, 240, agent.root_key)
      deploy = IcAgent::Deployment.new(writer, id)
      plan = deploy.plan(File.join(__dir__, 'counter.wasm'))
      events = []
      begin
        deploy.execute(plan, timeout: 30, cancelled: -> { !events.empty? }) { |*event| events << event }
        abort 'Cancellation ignored'
      rescue IcAgent::UnknownOutcomeError => e
        abort 'Unexpected submission' unless events == [[:stored_chunks, writer.get_principal.to_str, id, e.request_id]]

        types = IcAgent::Interface.new('ic').signature('stored_chunks')[2]
        writer.resume_update(id, e.request_id, types).wait(timeout: 30)
      end
      abort 'Unexpected writes' unless IcAgent::SystemState.canister_module_hash(writer, id).nil?
    end
    puts 'PASS deployment cancellation, status recovery and pooled connection reuse'
  ensure
    pool&.close
  end

  def self.run(agent, id, args, subnet, options)
    deployment = IcAgent::Deployment.new(agent, id)
    path = File.join(__dir__, 'counter.wasm')
    audit = []
    %i[install upgrade].each do |mode|
      result = deployment.execute(deployment.plan(path, mode: mode, persistence: mode == :upgrade ? :keep : nil), timeout: 60) do |method, sender, route, request|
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
    large_upgrade(agent, id, second, path)
    service.call('stop_canister', target)
    service.call('delete_canister', target)
    puts 'PASS PocketIC chunk install, upgrade, reuse, receipts and certified module hash'
  end

  def self.large_upgrade(agent, store, id, path)
    # Keep both inventory updates in the same expiry bucket on slow runners too.
    agent = agent.clone(freeze: false)
    expiry = agent.get_expiry_date
    agent.define_singleton_method(:get_expiry_date) { expiry }
    agent.nonce_factory = nil

    deployment = IcAgent::Deployment.new(agent, id, store: store)
    # A custom section creates two identical full chunks and a trailing partial chunk.
    Tempfile.create('counter') do |file|
      file.binmode
      file.write(File.binread(path))
      file.write([0].pack('C') + LEB128.encode_unsigned(3 << 20).string.b)
      3.times { file.write([0].pack('C') * (1 << 20)) }
      file.flush
      plan = deployment.plan(file.path, mode: :upgrade, persistence: :keep)
      abort 'Expected duplicate chunks' unless plan.hashes.size == 4 && plan.hashes.uniq.size == 3

      original_listing = interrupt_and_reconcile(agent, deployment, plan)
      original = agent.client.method(:submit)
      submissions = Hash.new(0)
      agent.client.define_singleton_method(:submit) do |route, rid, body|
        response = original.call(route, rid, body)
        content = IcAgent::CBOR.decode(body)
        content = content.value if content.is_a?(IcAgent::CBOR::Tagged)
        method = content.dig('content', 'method_name')
        submissions[method] += 1
        if method == 'install_chunked_code'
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
      abort 'Unexpected listing route' unless steps.first.take(2) == [:stored_chunks, store]
      abort 'Repeated listing ID' if steps.first.last == original_listing
      expected = { 'stored_chunks' => 1, 'upload_chunk' => 2, 'install_chunked_code' => 1 }
      abort 'Unexpected resume submissions' unless submissions == expected
      abort 'Wrong installed hash' unless IcAgent::SystemState.canister_module_hash(agent, id) == plan.module_hash.unpack1('H*')
      puts 'PASS PocketIC four chunks, one confirmed plus two resumed uploads, one install recovered by ID'
    end
  end

  def self.interrupt_and_reconcile(agent, deployment, plan)
    listing = nil
    upload = nil
    deployment.execute(plan) do |method, _, route, rid|
      abort 'Unexpected chunk store' unless route == plan.store
      listing = rid if method == :stored_chunks
      next unless method == :upload_chunk

      upload = rid
      raise IOError, 'Simulated journal interruption'
    end
    abort 'Expected interrupted upload'
  rescue IcAgent::UnknownOutcomeError => e
    abort 'Missing upload receipt' unless listing && upload && upload == e.request_id

    types = IcAgent::Interface.new('ic').signature('upload_chunk')[2]
    reply = agent.resume_update(plan.store, upload, types).wait
    abort 'First chunk unconfirmed' unless reply.dig(0, 'value', 'hash') == plan.hashes.first.bytes

    listing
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
    expect_denied = lambda do |reader, sid|
      reader.read_canister_snapshot_metadata(id, sid).wait
      abort 'Expected snapshot rejection'
    rescue IcAgent::RejectError => e
      abort 'Missing rejection code' unless e.reject_code.is_a?(Integer)
    end
    other = IcAgent::Agent.new(IcAgent::Identity.new, agent.client, nil, 240, agent.root_key)
    expect_denied.call(IcAgent::Standards::Management.new(other), snapshot)
    expect_denied.call(service, first) unless first == snapshot
    metadata = service.read_canister_snapshot_metadata(id, snapshot).wait.dig(0, 'value')
    abort 'Unexpected snapshot size' unless metadata.fetch('wasm_module_size') == File.size(path)
    output = StringIO.new(''.b)
    service.download_snapshot(id, snapshot, io: output, length: File.size(path), chunk_size: (File.size(path) + 1) / 2)
    abort 'Snapshot bytes changed' unless output.string == File.binread(path)
    puts 'PASS PocketIC snapshot metadata and segmented Wasm download'
    require_relative 'import'
    ImportCheck.run(agent, service, id, snapshot, metadata)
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
    expect_denied.call(service, snapshot)
    abort 'Snapshot remains' unless list.call.empty?
    puts 'PASS PocketIC snapshot replace, list, restore code and state, explicit start and delete'
  end
end
