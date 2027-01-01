# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require_relative '../support/certified_sender'

RSpec.describe '1.12 public API' do
  it 'preserves the ledger and index on partial discovery errors' do
    allow(reader).to receive(:query_raw).and_return([{ 'value' => [{ 'name' => 'ICRC-1' }] }])
    allow(reader).to receive(:query_raw).with(assets.last.details['ledger'], any_args).and_raise(IcAgent::TransportError)
    rows = portfolio.capabilities(assets: assets)
    expect(rows.first.details[:standards]).to eq(['ICRC-1'])
    expect(rows.last.index).to eq(1)
    expect(rows.last.error).to eq('IcAgent::TransportError')
  end

  it 'binds chunk confirmations to the digest and chunk size' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'a'), 'abc')
      api = IcAgent::CertifiedAssets
      plan = api.diff(dir, manifest: {}, chunk_size: 1)
      args = { sha256: plan.chunks['/a'][:sha256], size: 1, confirmed: [1] }
      expect(api.missing_chunks(plan, '/a', **args).to_a).to eq([0, 2])
      [{ size: 2 }, { sha256: 'f' * 64 }, { confirmed: [1, 1] }, { confirmed: [3] }].each do |change|
        expect { api.missing_chunks(plan, '/a', **args.merge(change)) }.to raise_error(ArgumentError)
      end
    end
  end

  it 'rejects malformed wallet permission results' do
    permissions['result']['scopes'] = nil
    expect { signer.request(permissions) }.to raise_error(IcAgent::VerificationError)
  end

  let(:reader) { double('reader') }
  let(:directory) { IcAgent::PublicCanisters.new(reader, network: :ic) }
  let(:owner) { IcAgent::Standards::Account.new('2vxsx-fae') }
  let(:assets) { %w[ICP ckBTC].map { |name| directory.assets.fetch(name) } }
  let(:portfolio) { IcAgent::Portfolio.new(directory) }
  let(:wallet) { IcAgent::Standards::CyclesWallet.new(reader, '2vxsx-fae') }
  let(:signer) { IcAgent::SignerCall.new(canister_id: '2vxsx-fae', sender: 'rrkah-fqaaa-aaaaa-aaaaq-cai',
                                         method: 'go', arg: "DIDL\x00\x00".b) }
  let(:permissions) do
    { 'id' => signer.permissions['id'], 'jsonrpc' => '2.0',
      'result' => { 'scopes' => [{ 'scope' => { 'method' => 'icrc49_call_canister' }, 'state' => 'granted' }] } }
  end
  let(:session) { IcAgent::AI::Session.new(IcAgent::AI::Client.new(directory), model: 'm', max_cycles: 100, max_turns: 2) }

  it 'rejects previous permissions while requesting a grant and after a refresh' do
    old = permissions
    signer.request_permissions
    expect { signer.request(old) }.to raise_error(IcAgent::VerificationError)
    fresh = old.merge('id' => signer.permissions.fetch('id'))
    expect { signer.approve { true }.request(old) }.to raise_error(IcAgent::VerificationError)
    expect(signer.approve { true }.request(fresh)['method']).to eq('icrc49_call_canister')
  end

  it 'consumes one permission response across competing approvals' do
    payload = permissions
    expect(signer.call_permitted?(payload)).to be(true)
    grants = Array.new(4) { signer.approve { true } }
    results = grants.map do |grant|
      Thread.new do
        grant.request(payload)
      rescue IcAgent::VerificationError
        nil
      end
    end
    expect(results.map(&:value).compact.size).to eq(1)
  end

  it 'returns amounts in input order' do
    allow(reader).to receive(:query_raw).and_return([{ 'value' => 42 }])
    entries = portfolio.balances(account: owner, assets: assets)
    expect(entries.map(&:asset)).to eq(assets)
    expect(entries.map(&:amount)).to eq([42, 42])
  end

  it 'preserves partial errors without exposing request data' do
    allow(reader).to receive(:query_raw).and_return([{ 'value' => -1 }], [{ 'value' => 9 }])
    entries = portfolio.balances(account: owner, assets: assets, concurrency: 1)
    expect(entries.map(&:error)).to eq(['IcAgent::ProtocolError', nil])
    expect(entries.map(&:index)).to eq([0, 1])
  end

  [0, 17, 1.2].each do |width|
    it "refuses pool width #{width}" do
      expect { portfolio.balances(account: owner, assets: assets, concurrency: width) }.to raise_error(ArgumentError)
    end
  end

  it 'rejects symbols before dispatch' do
    expect { portfolio.balances(account: owner, assets: assets + ['ICP']) }.to raise_error(ArgumentError)
  end

  it 'reads wallet metadata and pages without updates' do
    answers = { 'wallet_api_version' => '0.3.0', 'wallet_balance128' => { 'amount' => 5 }, 'get_controllers' => [],
                'get_custodians' => [], 'get_events128' => [] }
    allow(reader).to receive(:query_raw) do |_, name, *_|
      (name == 'list_managed_canisters' ? [[], 0] : [answers.fetch(name.to_s)]).map { |v| { 'value' => v } }
    end
    expect(wallet.current_balance).to eq(5)
    expect(wallet.controllers).to eq([])
    expect(wallet.custodians).to eq([])
    expect(wallet.events(from: 1, to: 3)).to eq([])
    expect(wallet.managed_canisters(from: 1, to: 3)).to eq([[], 0])
  end

  it 'reads legacy balances on old versions' do
    allow(reader).to receive(:query_raw).and_return([{ 'value' => '0.2.0' }], [{ 'value' => { 'amount' => 4 } }])
    expect(wallet.current_balance).to eq(4)
  end

  it 'rejects malformed versions without fallback' do
    allow(reader).to receive(:query_raw).and_return([{ 'value' => 'other' }])
    expect { wallet.current_balance }.to raise_error(IcAgent::ProtocolError)
  end

  [-1, 0, 1001, 1.2].each do |last|
    it "bounds event pages to #{last}" do
      expect { wallet.events(from: 0, to: last) }.to raise_error(ArgumentError)
    end
  end

  it 'limits settings previews' do
    api = IcAgent::Standards::Management
    settings = { 'log_memory_limit' => 4096, 'status_visibility' => { 'controllers' => nil } }
    expect(api.settings_diff(settings, settings.merge('log_memory_limit' => 0))).to eq('log_memory_limit' => [4096, 0])
    expect { api.settings_diff(settings, 'unknown' => 1) }.to raise_error(ArgumentError)
    expect { api.settings_diff(settings, 'status_visibility' => {}) }.to raise_error(ArgumentError)
  end

  it 'reserves costs once and keeps only authenticated proxy costs' do
    plan = session.prompt('hello', max_cycles: 80)
    expect(session.remaining).to eq(20)
    allow(directory).to receive(:decode_proxy).and_return('message' => { 'tool_calls' => [], 'content' => ['hello'] })
    session.accept(plan, ''.b, spent_cycles: 30)
    expect(session.remaining).to eq(70)
    expect(session.turns).to eq(1)
    expect { session.accept(plan, ''.b, spent_cycles: 30) }.to raise_error(IcAgent::ProtocolError)
    session.prompt('again')
    expect(session.to_s).not_to include('hello')
    expect { session.prompt('no') }.to raise_error(IcAgent::ProtocolError)
  end

  it 'does not release an uncertain reservation' do
    plan = session.prompt('hello')
    expect { session.accept(plan, ''.b, spent_cycles: 101) }.to raise_error(ArgumentError)
    expect(session.remaining).to eq(0)
    expect { session.prompt('again') }.to raise_error(IcAgent::TimeoutError)
  end

  it 'supports cancellation before planning' do
    session.cancel
    expect { session.prompt('hello') }.to raise_error(IcAgent::TimeoutError)
  end

  [0, -1, 101, 1.2].each do |amount|
    it "rejects reservation #{amount}" do
      expect { session.prompt('hello', max_cycles: amount) }.to raise_error(ArgumentError)
    end
  end

  it 'binds signed results to the requesting session' do
    rpc = signer.request(permissions)
    expect(signer.consent_arguments['arg']).to eq(Base64.strict_decode64(rpc['params']['arg']))
    expect(signer.inspect).not_to include('DIDL')
    expect { signer.verified_reply(permissions) }.to raise_error(IcAgent::VerificationError)
    expect { signer.verified_reply(rpc.merge('result' => { 'contentMap' => '!' })) }.to raise_error(IcAgent::VerificationError)
  end

  it 'verifies an actual reply proof and rejects a different call' do
    rpc = signer.request(permissions)
    params = rpc.fetch('params')
    now = Time.now.to_i * 10**9
    content = { 'request_type' => 'call', 'method_name' => 'go', 'canister_id' => "\x04".b,
                'arg' => Base64.strict_decode64(params['arg']), 'sender' => IcAgent::Principal.from_str(params['sender']).bytes,
                'ingress_expiry' => now + 30 * 10**9, 'nonce' => Base64.strict_decode64(params['nonce']) }
    request = IcAgent::Utils.to_request_id(content)
    proof = [1, [2, 'reply'.b, [3, 'ok'.b]], [2, 'status'.b, [3, 'replied'.b]]]
    tree = [1, [2, 'request_status'.b, [2, request, proof]], [2, 'time'.b, [3, LEB128.encode_unsigned(now).string.b]]]
    msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(tree).unpack1('H*')
    signature = [BLS.sign(msg, 12345, sig_type: :g1).to_hex(compressed: true)].pack('H*')
    result = { 'contentMap' => Base64.strict_encode64(CertifiedSender.tagged(content)),
               'certificate' => Base64.strict_encode64(CertifiedSender.tagged('tree' => tree, 'signature' => signature)) }
    response = { 'jsonrpc' => '2.0', 'id' => rpc['id'], 'result' => result }
    expect(signer.verified_reply(response, root_key: CertifiedSender.root)).to eq('ok')
    result['contentMap'] = Base64.strict_encode64(CertifiedSender.tagged(content.merge('method_name' => 'other')))
    expect { signer.verified_reply(response, root_key: CertifiedSender.root) }.to raise_error(IcAgent::VerificationError)
  end

  %w[denied ask_on_use].each do |state|
    it "does not upgrade #{state} to granted" do
      permissions['result']['scopes'].first['state'] = state
      expect { signer.request(permissions) }.to raise_error(IcAgent::VerificationError)
    end
  end

  it 'checks the permission response id' do
    expect { signer.request(permissions.merge('id' => 'bad')) }.to raise_error(IcAgent::VerificationError)
  end

  it 'compares files without deleting missing paths' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'a'), 'abc')
      File.write(File.join(dir, 'b'), 'xyz')
      remote = { '/a' => '0' * 64, '/c' => '1' * 64 }
      agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, nil)
      gateway = IcAgent::HttpGateway.new(agent, canister_id: '2vxsx-fae')
      site = IcAgent::CertifiedAssets.new(gateway)
      plan = site.plan_sync(dir, manifest: remote, chunk_size: 2)
      expect([plan.added, plan.updated, plan.removed]).to eq([['/b'], ['/a'], ['/c']])
      expect(plan.chunks['/a'][:count]).to eq(2)
      allow(gateway).to receive(:get).with('/a').and_return(double(status: 200, body: 'abc'))
      expect(site.download('/a')).to eq('abc')
      [206, 302, 404].each do |status|
        allow(gateway).to receive(:get).with('/a').and_return(double(status: status, body: 'other'))
        expect { site.download('/a') }.to raise_error(IcAgent::ProtocolError, /#{status}/)
      end
      File.symlink('/tmp', File.join(dir, 'link'))
      expect { site.plan_sync(dir, manifest: {}) }.to raise_error(ArgumentError)
    end
  end

  %w[../a /../b /. /a//b /%2f].each do |key|
    it "rejects manifest key #{key}" do
      expect { IcAgent::CertifiedAssets.diff('.', manifest: { key => 'f' * 64 }) }.to raise_error(ArgumentError)
    end
  end
end

RSpec.describe '1.12 limits' do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, nil) }
  let(:pool) { double('pool', close: nil) }
  let(:routes) { IcAgent::RouteProvider.new(['https://a.example'], max_concurrency: 1, per_origin: 1) { pool } }
  let(:ledger) { IcAgent::Standards::Ledger.new(agent, '2vxsx-fae') }

  it 'enforces admission and releases its slot' do
    allow(pool).to receive(:request) do
      expect(routes.stats[:active]).to eq(1)
      expect { routes.request(:get, '/') }.to raise_error(IcAgent::TransportError)
      IcAgent::HttpTransport::Response.new(200, {}, 'ok'.b)
    end
    routes.request(:get, '/')
    expect(routes.stats[:active]).to eq(0)
    routes.close
  end

  it 'counts requests in retired pools when a discovered URL returns' do
    target = '2vxsx-fae'
    nodes = [{ 'domain' => 'b.example' }]
    allow(IcAgent::SystemState).to receive(:api_boundary_nodes).and_return(nodes, [], nodes)
    other = double('other', close: nil)
    response = IcAgent::HttpTransport::Response.new(200, {}, 'ok'.b)
    router = IcAgent::RouteProvider.new(['https://a.example'], per_origin: 1) do |url|
      url == 'https://a.example' ? pool : other
    end
    router.discover!(agent, target)
    allow(pool).to receive(:request) do
      router.request(:get, '/b')
      expect(router.request(:get, '/again')).to eq(response)
      response
    end
    allow(other).to receive(:request).with(:get, '/b') do
      2.times { router.discover!(agent, target) }
      expect { router.request(:get, '/extra') }.to raise_error(IcAgent::TransportError, /capacity/)
      response
    end
    allow(other).to receive(:request).with(:get, '/again').and_return(response)
    router.request(:get, '/a')
    expect(router.stats[:active]).to eq(0)
  ensure
    router&.close
  end

  it 'refreshes only on explicit start and joins on close' do
    ready = Queue.new
    allow(IcAgent::SystemState).to receive(:api_boundary_nodes) { ready << true; [] }
    begin
      expect(routes.start(agent, '2vxsx-fae')).to equal(routes)
      expect(ready.pop(timeout: 2)).to be(true)
      expect { routes.start(agent, '2vxsx-fae') }.to raise_error(IcAgent::TransportError)
    ensure
      routes.close
    end
    expect(routes.stats[:closed]).to be(true)
  end

  it 'observes a failed refresh' do
    allow(routes).to receive(:discover!).and_raise(IcAgent::VerificationError)
    routes.start(agent, '2vxsx-fae')
    Timeout.timeout(2) { Thread.pass until routes.stats[:refresh_failed] }
  ensure
    routes.close
  end

  [0, -2, 1.5].each do |n|
    it "rejects capacity #{n}" do
      expect { IcAgent::RouteProvider.new(['https://a.example'], max_concurrency: n) }.to raise_error(ArgumentError)
    end
  end

  [nil, {}, false, { 'network' => 'other' }].drop(1).each do |bad|
    it "does not silently reset #{bad.inspect}" do
      expect { ledger.sync_verified(bad, network: 'ic') {} }.to raise_error(IcAgent::VerificationError)
    end
  end

  it 'checks a checkpoint before delivering any block' do
    klass = IcAgent::Standards::Ledger.const_get(:ChainReplay)
    replay = double('replay')
    allow(klass).to receive(:new).with(anything, '2vxsx-fae', anything).and_return(replay)
    allow(replay).to receive(:replay).and_yield(0, {}, 'a' * 32).and_yield(1, {}, 'a' * 32)
    saved = []
    ledger.sync_verified(nil, network: 'ic') { |_, point| saved << point }
    expect(saved.map { |p| p['index'] }).to eq([0, 1])
    expect { ledger.sync_verified(saved.first, network: 'ic') { raise IOError } }.to raise_error(IOError)
    mismatch = saved.first.merge('hash' => '0' * 64)
    expect { ledger.sync_verified(mismatch, network: 'ic') { raise } }.to raise_error(IcAgent::VerificationError)
  end

  it 'compares DID method signatures' do
    Dir.mktmpdir do |dir|
      a = File.join(dir, 'a.did')
      b = File.join(dir, 'b.did')
      File.write(a, 'service : { old : () -> (); run : (nat) -> () }')
      File.write(b, 'service : { new : () -> (); run : (text) -> () }')
      expect(IcAgent::Codegen.diff(a, b)).to eq(added: ['new'], removed: ['old'], changed: ['run'])
    end
  end

  it 'renders record, tuple and variant types' do
    source = 'service : { run : (record { x : nat }) -> (variant { ok : record { text; nat }; err : text }) }'
    sig = IcAgent::Codegen.new(source, 'Typed').send(:render)[:rbs]
    expect(sig).to include('"x" => Integer', '"err" => String', '"_0_" => String', '"_1_" => Integer')
  end
end

RSpec.describe '1.12 wire schemas' do
  let(:codec) { IcAgent::Candid }
  let(:t) { IcAgent::Candid::BaseTypes }

  it 'compares recursive signatures across separate compilations' do
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'list.did')
      File.write(file, 'type L = opt record { value : nat; next : L }; service : { get : () -> (L) query }')
      expect(IcAgent::Codegen.diff(file, file)[:changed]).to be_empty
    end
  end

  it 'reads new values with the same header and still rejects truncation' do
    record = t.record('a' => t.nat8)
    wire = codec.encode_bytes([{ type: record, value: { 'a' => 9 } }])
    expect(codec.decode_bytes(wire, [record]).first['value']).to eq('a' => 9)
    wire.setbyte(-1, 10)
    expect(codec.decode_bytes(wire, [record]).first['value']).to eq('a' => 10)
    expect { codec.decode_bytes(wire.chop, [record]) }.to raise_error(StandardError)
  end

  it 'preserves legacy byte arrays without spending the explicit blob budget' do
    type = t.vec(t.nat8)
    wire = codec.encode_bytes([{ type: type, value: [0, 128, 255] }])
    expect(codec.decode_bytes(wire, [type], blob_limit: 0).first['value']).to eq([0, 128, 255])
    expect { codec.decode_bytes(wire.chop, [type]) }.to raise_error(ArgumentError, /end of buffer/)
  end

  it 'checks signed and unsigned argument ranges before packing' do
    args = [{ type: t.nat8, value: 255 }, { type: t.int32, value: -(2**31) }]
    expect(codec.decode_bytes(codec.encode_bytes(args)).map { |r| r['value'] }).to eq([255, -(2**31)])
    args.first[:value] = 256
    expect { codec.encode_bytes(args) }.to raise_error(IcAgent::TypeError)
  end
end
