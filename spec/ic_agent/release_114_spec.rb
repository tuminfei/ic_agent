# frozen_string_literal: true

require "tmpdir"

RSpec.describe IcAgent::AgentConfig do
  [{ max_concurrency: 0 }, { max_concurrency: 65 }, { per_origin: 0 }, { per_origin: 17 },
   { update_timeout: Float::INFINITY }, { query_timeout: Float::NAN }, { query_timeout: -1 },
   { update_timeout: 0 }, { delegation_age: 0 }, { delegation_age: 1_209_601 }, { read_retries: 4 },
   { read_retries: -1 }, { strategy: :random }, { observer: 'log' }].each do |options|
    it "rejects invalid policy #{options}" do
      expect { described_class.new(**options) }.to raise_error(ArgumentError)
    end
  end

  it 'owns and closes routes on exceptional exit' do
    config = described_class.new(strategy: :latency, read_retries: 1, delegation_age: 60)
    expect_any_instance_of(IcAgent::RouteProvider).to receive(:close).and_call_original
    expect do
      config.open(IcAgent::Identity.anonymous) do |agent|
        expect(agent.verify_query_signatures?).to be(true)
        expect(agent.send(:delegation_age)).to eq(60)
        raise IOError
      end
    end.to raise_error(IOError)
  end

  it 'prevents a query verification opt-out' do
    expect { IcAgent::Agent.new(nil, nil, config: described_class.new, verify_query_signatures: false) }.to raise_error(ArgumentError)
  end

  it 'requires scoped use' do
    expect { described_class.new.open(nil) }.to raise_error(ArgumentError)
  end

  it 'redacts callbacks from diagnostics' do
    expect(described_class.new(observer: ->(*) {}).inspect).not_to include('Proc')
  end
end

RSpec.describe IcAgent::SignerCall do
  let(:call) do
    described_class.new(canister_id: 'rrkah-fqaaa-aaaaa-aaaaq-cai', sender: 'ryjl3-tyaaa-aaaaa-aaaba-cai',
                        method: 'demo', arg: IcAgent::Candid.encode_bytes([]))
  end

  def reply(*states)
    scopes = states.map { |state| { 'scope' => { 'method' => 'icrc49_call_canister' }, 'state' => state } }
    call.permissions.merge('result' => { 'scopes' => scopes })
  end

  [[], ['denied'], ['ask'], ['granted']].each do |states|
    it "discovers call capability for #{states}" do
      expect(call.call_permitted?(reply(*states))).to eq(states == ['granted'])
    end
  end

  it 'rejects ambiguous permissions' do
    expect { call.call_permitted?(reply('granted', 'denied')) }.to raise_error(IcAgent::VerificationError)
  end

  it 'invalidates approval even on denial' do
    grant = call.approve { true }
    expect { grant.request(reply('denied')) }.to raise_error(IcAgent::VerificationError)
    expect { grant.request(reply('granted')) }.to raise_error(IcAgent::VerificationError)
  end

  it 'has one winner among competing approval consumers' do
    grant = call.approve { true }
    response = reply('granted')
    results = Array.new(4) do
      Thread.new do
        grant.request(response)
      rescue IcAgent::VerificationError
        nil
      end
    end
    expect(results.map(&:value).compact.size).to eq(1)
  end
end

RSpec.describe IcAgent::RejectError do
  ['IC123', 'IC00000', 'ic9999', "IC0001\n", 42, nil, 'IC0503'].each do |code|
    it "filters IC error metadata #{code.inspect}" do
      error = described_class.new(request_id: 'x', error_code: code, reject_message: 'hidden')
      expect(error.error_code).to eq(code == 'IC0503' ? code : nil)
      expect(error.phase).to eq(:query)
      expect(error.inspect).not_to include('hidden')
    end
  end

  it 'preserves transport diagnostics on reconciliation' do
    error = IcAgent::ProtocolError.new('read', phase: :read, http_status: 429).with_request_id('id')
    expect([error.phase, error.http_status, error.request_id]).to eq([:read, 429, 'id'])
  end
end

RSpec.describe IcAgent::AI::Account do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.new, nil) }
  let(:owner) { agent.get_principal.to_str }
  let(:account) { described_class.new(agent) }

  def serve(method, value)
    schema = IcAgent::Ast::Compiler.compile(File.read('lib/ic_agent/public_canisters/registry/llm.did'))
    type = schema.fetch(method)[1].first
    allow(agent).to receive(:operation_copy).and_return(agent)
    expect(agent).to receive(:query_bytes).with(anything, method, IcAgent::Candid.encode_bytes([]))
                                          .and_return(IcAgent::Candid.encode_bytes([{ type: type, value: value }]))
  end

  it 'rejects anonymous callers' do
    expect { described_class.new(IcAgent::Agent.new(IcAgent::Identity.anonymous, nil)) }.to raise_error(ArgumentError)
  end

  it 'rejects an identity change before I/O' do
    bound = account
    agent.identity = IcAgent::Identity.new
    expect { bound.profile }.to raise_error(IcAgent::VerificationError)
  end

  it 'preserves large balances' do
    serve('v1_profile', { 'balance' => 2**96 })
    expect(account.profile.fetch('balance')).to eq(2**96)
    expect(account.inspect).not_to include(owner)
  end

  [[], [9], [10], [11]].each do |expiry|
    it "reports key expiry #{expiry}" do
      key = { 'expires_at' => expiry, 'id' => 'fixture', 'created_at' => 1, 'name' => [], 'spending_limit' => [0] }
      serve('v1_apikey_list', [key])
      expect(account.api_keys(now_ns: 10).first).to eq(key.merge('expired' => expiry.first && expiry.first <= 10))
    end
  end

  it 'does not retain revoked keys' do
    serve('v1_apikey_list', [])
    expect(account.api_keys).to be_empty
  end

  it 'rejects invalid clocks' do
    expect { account.api_keys(now_ns: -1) }.to raise_error(ArgumentError)
  end

  [true, false].each do |match|
    it "checks allowance payer match=#{match}" do
      row = { 'payer' => match ? owner : 'aaaaa-aa', 'spender' => owner, 'limit' => 2**99, 'spent' => 1, 'created_at' => 2 }
      serve('v1_allowance_list_granted', [row])
      if match
        expect(account.granted_allowances).to eq([row])
      else
        expect { account.granted_allowances }.to raise_error(IcAgent::VerificationError)
      end
    end
  end
end

RSpec.describe IcAgent::Standards::Management do
  let(:manager) { described_class.new(nil) }
  let(:params) { { name: 'test_key', path: ['x'.b], max_cycles: 1, algorithm: :ed25519 } }

  [{ path: ['x'] }, { path: ['x'.b * 256] }, { algorithm: :unknown }, { name: '' }, { max_cycles: -1 },
   { canister_id: 'aaaaa-aa' }, { canister_id: '2vxsx-fae' }].each do |bad|
    it "validates key request #{bad.keys.first} #{bad.values.first.inspect[0, 12]}" do
      expect { manager.schnorr_key_request(**params.merge(bad)) }.to raise_error(ArgumentError)
    end
  end

  it 'requires an opaque canister target in the IC size range' do
    ['x'.b * 30, 'x'.b * 28 + "\x02".b].each do |bytes|
      target = IcAgent::Principal.new(bytes: bytes).to_str
      expect { manager.schnorr_key_request(**params, canister_id: target) }.to raise_error(ArgumentError)
      expect { manager.vetkd_key_request(name: 'k', context: ''.b, max_cycles: 1, canister_id: target) }.to raise_error(ArgumentError)
    end
  end

  it 'keeps public key validation mandatory on the generic proxy' do
    %i[schnorr_public_key vetkd_public_key].each do |method|
      expect { manager.proxy_request(method, {}, max_cycles: 1) }.to raise_error(ArgumentError, /typed/)
    end
  end

  [:ed25519, :bip340secp256k1, :vetkd].each do |kind|
    [true, false].each do |valid|
      it "checks #{kind} key length valid=#{valid}" do
        if kind == :vetkd
          plan = manager.vetkd_key_request(name: 'key', context: ''.b, max_cycles: 1)
          row = { 'public_key' => [2] * 96 }
        else
          plan = manager.schnorr_key_request(**params.merge(algorithm: kind, canister_id: 'ryjl3-tyaaa-aaaaa-aaaba-cai'))
          row = { 'public_key' => [2] * (kind == :ed25519 ? 32 : 33), 'chain_code' => [0] * 32 }
        end
        row['public_key'].pop unless valid
        type = IcAgent::Interface.new('ic').signature(plan.method_name).last.first
        bytes = IcAgent::Candid.encode_bytes([{ type: type, value: row }])
        if valid
          expect(manager.decode_proxy(plan, bytes)).to eq(row)
        else
          expect { manager.decode_proxy(plan, bytes) }.to raise_error(IcAgent::ProtocolError)
        end
      end
    end
  end
end

RSpec.describe IcAgent::PublicCanisters do
  let(:agent) { double('read-only') }
  let(:catalog) { described_class.new(agent, network: :ic) }

  %i[bitcoin_testnet4 ethereum_sepolia].each do |chain|
    it "isolates #{chain} records" do
      expect(described_class.test_deployment(chain)).to be_frozen
    end
  end

  it 'rejects symbol-based deployment lookup' do
    expect { described_class.test_deployment(:ckBTC) }.to raise_error(ArgumentError)
  end

  %i[evm solana].each do |kind|
    it "lists #{kind} providers by query" do
      expect(agent).to receive(:query_raw).with(anything, 'getProviders', anything, anything, anything)
                                          .and_return([{ 'value' => [] }])
      expect(catalog.rpc_providers(kind)).to eq([])
    end

    [9, 11].each do |cost|
      it "compares #{kind} query cost #{cost} against the ceiling" do
        plan = kind == :evm ? catalog.evm_block_request(number: 1, max_cycles: 10) : catalog.solana_slot_request(max_cycles: 10)
        method = "#{plan.method_name}CyclesCost"
        type = IcAgent::Ast::Compiler.compile(File.read("lib/ic_agent/public_canisters/registry/#{kind}.did")).fetch(method)[1].first
        bytes = IcAgent::Candid.encode_bytes([{ type: type, value: { 'Ok' => cost } }])
        expect(agent).to receive(:query_bytes).with(plan.canister, method, plan.arguments).and_return(bytes)
        expect(catalog.rpc_cost(plan)).to eq(cycles: cost, within_budget: cost <= 10)
      end
    end
  end

  it 'rejects an altered target before I/O' do
    plan = catalog.solana_slot_request(max_cycles: 5)
    expect { catalog.rpc_cost(plan.with(canister: 'aaaaa-aa')) }.to raise_error(ArgumentError)
  end

  { 'ckBTC' => 'retrieve_btc_status_v2', 'ckDOGE' => 'retrieve_doge_status', 'ckSOL' => 'deposit_sol_status' }.each do |symbol, method|
    it "identifies #{symbol} observations without asserting finality" do
      operation = symbol == 'ckSOL' ? :deposit : :withdrawal
      bridge = catalog.bridges.for_asset(catalog.assets.fetch(symbol))
      expect(agent).to receive(:query_raw).with(anything, method, anything, anything, anything)
                                          .and_return([{ 'value' => { 'Pending' => nil } }])
      result = bridge.transfer_status(operation: operation, block_index: 1)
      expect(result).to include(state: 'Pending', id: 1)
      expect(result).not_to have_key(:settled)
    end
  end
end

RSpec.describe IcAgent::HttpCertification do
  let(:a) { 'a'.b * 32 }
  let(:b) { 'b'.b * 32 }

  def proof(left, right, value = ''.b)
    [1, [2, left, [3, ''.b]], [2, right, [3, value]]]
  end

  it 'selects a disclosed response digest under an exact static site path' do
    expect { described_class.send(:check_path, proof(a, b), [b], site: true) }.not_to raise_error
  end

  %i[duplicate reversed missing malformed ordinary].each do |scenario|
    it "rejects #{scenario} siblings" do
      tree = case scenario
             when :duplicate then proof(a, a)
             when :reversed then proof(b, a)
             when :malformed then proof(a, b, 'body'.b)
             else proof(a, b)
             end
      key = scenario == :missing ? 'c'.b * 32 : a
      expect { described_class.send(:check_path, tree, [key], site: scenario != :ordinary) }.to raise_error(IcAgent::VerificationError)
    end
  end
end

RSpec.describe IcAgent::Codegen do
  def client(did)
    source = described_class.new("service : { #{did} }", 'ExampleClient').send(:render).fetch(:rb)
    Module.new.tap { |mod| mod.module_eval(source) }.const_get(:ExampleClient).allocate
  end

  it 'routes generated helpers to separate query and update paths' do
    sample = client('read : (nat) -> (nat) query; set : (nat) -> ()')
    actor = double('actor')
    sample.instance_variable_set(:@actor, actor)
    expect(actor).to receive(:query_async).with('read', 5, pool: :pool)
    expect(actor).to receive(:submit_update).with('set', 6)
    sample.async_read(5, pool: :pool)
    sample.submit_set(6)
  end

  it 'reserves actual DID method names over generated helpers' do
    sample = client('read : () -> () query; async_read : () -> () query')
    actor = double('actor')
    sample.instance_variable_set(:@actor, actor)
    expect(actor).to receive(:invoke).with('async_read')
    sample.async_read
  end
end

RSpec.describe IcAgent::CertifiedAssets::Inventory do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.new, nil) }
  let(:id) { 'rrkah-fqaaa-aaaaa-aaaaq-cai' }
  let(:pin) { '1' * 64 }

  def joint_state(digest, did)
    key = IcAgent::Principal.from_str(id).bytes
    paths = [['canister', key, 'module_hash'], ['canister', key, 'metadata', 'candid:service']]
    metadata = did ? [2, 'metadata'.b, [2, 'candid:service'.b, [3, did]]] : [4, 'x'.b * 32]
    tree = [2, 'canister'.b, [2, key, [1, metadata, [2, 'module_hash'.b, [3, digest]]]]]
    copy = agent.send(:operation_copy)
    allow(agent).to receive(:operation_copy).and_return(copy)
    expect(copy).to receive(:read_state_raw).once.with(id, paths).and_return(IcAgent::CBOR::Tagged.new(55_799, { 'tree' => tree }))
  end

  %i[legacy static_site].each do |profile|
    it "pins #{profile} in a single state read" do
      joint_state([pin].pack('H*'), File.binread("lib/ic_agent/assets/#{profile}.did"))
      reader = described_class.discover(agent, canister_id: id, module_sha256: pin)
      digest = Digest::SHA256.digest('hello')
      encoding = if profile == :legacy
                   { 'content_encoding' => 'identity', 'sha256' => [digest.bytes] }
                 else
                   { 'encoding' => { 'Identity' => nil }, 'sha256' => digest.bytes }
                 end
      allow(reader).to receive(:entries).and_return([{ 'key' => '/test', 'encodings' => [encoding] }])
      Dir.mktmpdir do |dir|
        File.binwrite(File.join(dir, 'test'), 'hello')
        plan = reader.plan_sync(dir, manifest: { '/test' => digest.unpack1('H*') })
        expect(plan.chunks).to be_empty
        expect { reader.plan_sync(dir, manifest: {}) }.to raise_error(IcAgent::VerificationError)
      end
    end
  end

  it 'rejects a different module even with the correct DID' do
    joint_state('x'.b * 32, File.binread('lib/ic_agent/assets/legacy.did'))
    expect { described_class.discover(agent, canister_id: id, module_sha256: pin) }.to raise_error(IcAgent::VerificationError)
  end

  it 'refuses pruned certified metadata' do
    joint_state([pin].pack('H*'), nil)
    expect { described_class.discover(agent, canister_id: id, module_sha256: pin) }.to raise_error(IcAgent::VerificationError)
  end

  it 'rejects digestless legacy identity encodings' do
    reader = described_class.new(agent, canister_id: id, profile: :legacy)
    allow(reader).to receive(:entries).and_return([{ 'key' => '/x', 'encodings' => [{ 'content_encoding' => 'identity', 'sha256' => [] }] }])
    Dir.mktmpdir do |dir|
      expect { reader.plan_sync(dir, manifest: {}) }.to raise_error(IcAgent::VerificationError)
    end
  end
end

RSpec.describe IcAgent::Standards::Ledger do
  it 'resumes only after an exact checkpoint in the verified suffix' do
    ledger = described_class.new(nil, 'ryjl3-tyaaa-aaaaa-aaaba-cai')
    rows = [[1, { 'Nat' => 1 }], [2, { 'Text' => 'test' }]]
    allow(ledger).to receive(:certified_blocks).and_return(rows.take(1), rows)
    _, point = ledger.certified_since(nil, count: 1)
    expect(ledger.certified_since(point, count: 2).first).to eq(rows.drop(1))
    expect { ledger.certified_since(point.merge('hash' => '0' * 64), count: 2) }.to raise_error(IcAgent::VerificationError)
  end
end

RSpec.describe IcAgent::Agent do
  it 'uses distinct default async budgets and a shorter delegation lifetime' do
    policy = IcAgent::AgentConfig.new(query_timeout: 5, update_timeout: 45, delegation_age: 600)
    policy.open(IcAgent::Identity.anonymous) do |agent|
      expect(agent.send(:default_call_options, :query).timeout).to eq(5)
      expect(agent.send(:default_call_options, :update).timeout).to eq(45)
      expect(agent.send(:certification).instance_variable_get(:@delegation_age)).to eq(600 * 10**9)
    end
  end

  it 'keeps a certified diagnostic with the original request ID' do
    agent = described_class.new(IcAgent::Identity.anonymous, nil)
    allow(IcAgent::Certificate).to receive(:lookup_result) do |path, _|
      [:found, { 'reject_message' => 'test', 'reject_code' => "\x05".b, 'error_code' => 'IC0503'.b }.fetch(path.last)]
    end
    terminal = agent.send(:terminal_result, 'rejected', {}, 'req')
    expect { agent.send(:update_result, terminal, 'req', nil) }.to raise_error(IcAgent::RejectError) do |e|
      expect([e.request_id, e.error_code, e.source, e.phase]).to eq(%w[req IC0503] + %i[certified update])
    end
  end
end

RSpec.describe 'Configured public call budgets' do
  let(:target) { 'ryjl3-tyaaa-aaaaa-aaaba-cai' }
  let(:sender) { IcAgent::Identity.new }
  let(:transport) { Object.new }
  let(:config) { IcAgent::AgentConfig.new(query_timeout: 2, update_timeout: 3) }
  let(:agent) { IcAgent::Agent.new(sender, IcAgent::Client.new(transport: transport), config: config) }
  let(:actor) { IcAgent::Actor.new(agent, target, 'service : { lookup : () -> (nat) query; save : (nat) -> () }') }

  it 'counts encoding before dispatching a typed update' do
    observer = ->(event) { sleep 0.02 if event[:phase] == :encode }
    policy = IcAgent::AgentConfig.new(update_timeout: 0.01, observer: observer)
    writer = IcAgent::Agent.new(sender, IcAgent::Client.new(transport: transport), config: policy)
    service = IcAgent::Actor.new(writer, target, 'service : { save : (nat) -> () }')
    expect(transport).not_to receive(:request)
    expect { service.save(1) }.to raise_error(IcAgent::TimeoutError, /before dispatch/)
  end

  it 'passes the same query policy to raw, typed and batched async calls while allowing overrides' do
    pool = IcAgent::QueryPool.new(concurrency: 1)
    budgets = []
    allow(pool).to receive(:schedule) do |options|
      budgets << options.timeout
      double(value: [1])
    end
    agent.query_async(target, 'lookup', '4449444c0000', pool: pool)
    actor.query_async(:lookup, pool: pool)
    actor.query_many([[:lookup]], pool: pool)
    actor.query_many([[:lookup]], pool: pool, options: IcAgent::CallOptions.new(timeout: 9))
    expect(budgets.take(3)).to all(be_between(1, 2))
    expect(budgets.fetch(3)).to be_between(8, 9)
  ensure
    pool&.close
  end

  %i[query update status].each do |kind|
    it "retains bounded HTTP metadata on signed #{kind} relay" do
      transport.define_singleton_method(:request) do |_, _, **opts|
        raise 'Missing read budget' if kind != :update && !opts.fetch(:read_timeout).between?(0, 2)
        IcAgent::HttpTransport::Response.new(503, {}, 'private'.b)
      end
      options = { canister_id: target, sender: sender.sender.to_str }
      if kind == :status
        id = 'a'.b * 32
        signed = agent.sign_request_status(target, id)
      else
        signed = agent.public_send(:"sign_#{kind}", target, 'lookup', 'arg'.b)
        id = signed.request_id
        options.merge!(method_name: 'lookup', argument_hash: signed.argument_hash)
      end
      options[:request_id] = id
      Dir.mktmpdir do |dir|
        expect do
          case kind
          when :query then agent.query_signed(signed.to_bytes, **options)
          when :status then agent.request_status_signed(signed.to_bytes, **options)
          when :update then agent.submit_signed_update(signed.to_bytes, checkpoint: File.join(dir, 'record'), **options)
          end
        end.to raise_error(IcAgent::Error) do |error|
          expect([error.http_status, error.phase, error.request_id]).to eq([503, kind == :update ? :submit : :read, id])
          expect(error.message).not_to include('private')
        end
      end
    end
  end
end
