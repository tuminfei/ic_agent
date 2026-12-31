# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe '1.13 SDK' do
  root = File.expand_path("../../lib/ic_agent/assets", __dir__)
  JSON.parse(File.read(File.expand_path("../../test/fixtures/assets/sources.json", __dir__))).each do |name, (_, sha)|
    it "pins #{name} to its published bytes" do
      expect(Digest::SHA256.file("#{root}/#{name}.did").hexdigest).to eq(sha)
    end
    %w[http_request].concat(name == 'legacy' ? %w[list api_version get_asset_properties] :
      %w[version get_asset_details get_redirect_rules can_sync]).each do |method|
      it "pins the #{name} #{method} query" do
        expect(IcAgent::Codegen.describe("#{root}/#{name}.did").fetch(method).last).to eq('query')
      end
    end
  end

  it 'aggregates concurrent calls without exposing labels or request data' do
    observer = IcAgent::Metrics.new
    4.times.map do
      Thread.new do
        100.times { observer.call(phase: :http, completed: false, seconds: 0.25, arg: 'private') }
      end
    end.each(&:value)
    expect(observer.snapshot).to eq(http: { count: 400, failed: 400, seconds: 100.0, maximum: 0.25 })
    expect(observer.snapshot[:http]).to be_frozen
  end

  [{ phase: :unknown }, { seconds: -1.0 }, { seconds: Float::NAN }, { seconds: Float::INFINITY },
   { completed: 0 }, { phase: 'http' }].each do |event|
    it "ignores invalid metrics #{event.inspect}" do
      metrics = IcAgent::Metrics.new
      metrics.call({ phase: :http, seconds: 0.1, completed: true }.merge(event))
      expect(metrics.snapshot).to be_empty
    end
  end
end

RSpec.describe '1.13 SDK operations' do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, nil) }
  let(:directory) { IcAgent::PublicCanisters.new(agent, network: :ic) }
  let(:management) { IcAgent::Standards::Management.new(agent) }
  let(:signer) { IcAgent::SignerCall.new(canister_id: '2vxsx-fae', sender: 'rrkah-fqaaa-aaaaa-aaaaq-cai',
                                         method: 'go', arg: "DIDL\x00\x00".b) }
  let(:permissions) do
    { 'id' => signer.permissions['id'], 'jsonrpc' => '2.0',
      'result' => { 'scopes' => [{ 'scope' => { 'method' => 'icrc49_call_canister' }, 'state' => 'granted' }] } }
  end

  it 'ties explicit approval to immutable arguments once' do
    approval = signer.approve do |info|
      expect(info[:argument_sha256]).to eq(Digest::SHA256.hexdigest("DIDL\x00\x00"))
      true
    end
    expect { approval.dup }.to raise_error(TypeError)
    expect(approval.request(permissions).fetch('params').fetch('method')).to eq('go')
    expect { approval.request(permissions) }.to raise_error(IcAgent::VerificationError)
  end

  [false, nil, 1, 'yes'].each do |decision|
    it "rejects non-approval #{decision.inspect}" do
      expect { signer.approve { decision } }.to raise_error(IcAgent::VerificationError)
    end
  end

  it 'counts decision time and expires at the exact monotonic deadline' do
    now = 100.0
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { now }
    early = signer.approve(timeout: 2) { true }
    late = signer.approve(timeout: 2) do
      now += 1.99
      true
    end
    expect(early.request(permissions).fetch('method')).to eq('icrc49_call_canister')
    now = 102.0
    expect { late.request(permissions) }.to raise_error(IcAgent::TimeoutError)
  end

  it 'checks expiry again after preparing the wallet payload' do
    grant = signer.approve(timeout: 1) { true }
    payload = permissions
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(0.0, Float::INFINITY)
    expect { grant.request(payload) }.to raise_error(IcAgent::TimeoutError)
  end

  it 'closes an approval' do
    grant = signer.approve { true }
    grant.close
    expect { grant.request(permissions) }.to raise_error(IcAgent::VerificationError)
  end
  it 'serializes competing requests' do
    grant = signer.approve { true }
    payload = permissions
    calls = 8.times.map do
      Thread.new do
        grant.request(payload)
      rescue IcAgent::VerificationError
        nil
      end
    end
    expect(calls.map(&:value).compact.size).to eq(1)
  end

  it 'plans a mainnet fee history read' do
    plan = directory.evm_fee_history_request(number: 55, count: 4, percentiles: [10, 90], max_cycles: 2)
    expect(plan.method_name).to eq('eth_feeHistory')
    expect(plan.arguments).to start_with('DIDL')
  end
  [{ count: 0 }, { count: 20 }, { number: -1 }, { percentiles: [10, 10] },
   { percentiles: [34, 20] }, { percentiles: [-1] }, { percentiles: [101] }, { max_cycles: 0 }].each do |change|
    it "rejects fee history #{change}" do
      expect { directory.evm_fee_history_request(**{ number: 12, count: 2, max_cycles: 1 }.merge(change)) }.to raise_error(ArgumentError)
    end
  end
  it 'builds a Solana account plan' do
    plan = directory.solana_account_request(address: '1' * 32, max_cycles: 1)
    expect(plan.method_name).to eq('getAccountInfo')
  end
  it 'rejects a wrong Solana account' do
    expect { directory.solana_account_request(address: '0x123', max_cycles: 1) }.to raise_error(ArgumentError)
  end
  it 'decodes a consistent slot without executing the proxy' do
    plan = directory.solana_slot_request(max_cycles: 1)
    type = directory.send(:service_signature, :solana, 'getSlot')[1].first
    bytes = IcAgent::Candid.encode_bytes([{ type: type, value: { 'Consistent' => { 'Ok' => 101 } } }])
    expect(directory.rpc_result(plan, bytes)).to eq(status: :ok, value: 101)
  end
  it 'preserves provider disagreement' do
    plan = directory.solana_slot_request(max_cycles: 1)
    allow(directory).to receive(:decode_proxy).and_return('Inconsistent' => [['a', 1], ['b', 2]])
    expect(directory.rpc_result(plan, ''.b)).to eq(status: :inconsistent, providers: [['a', 1], ['b', 2]])
  end
  let(:baseline) { { address: 'a', network: :mainnet, confirmations: 6, height: 20, hash: 'a', outputs: [] } }
  it 'distinguishes a tip replacement from an additional output' do
    row = { 'outpoint' => { 'vout' => 1 } }
    delta = IcAgent::PublicCanisters::Bitcoin.changes(baseline, baseline.merge(hash: 'b', outputs: [row]))
    expect(delta).to eq(reorg_detected: true, added: [row], removed: [])
  end
  [{ network: :testnet }, { confirmations: 1 }, { address: 'b' }].each do |change|
    it "rejects unrelated bitcoin snapshots #{change}" do
      expect { IcAgent::PublicCanisters::Bitcoin.changes(baseline, baseline.merge(change)) }.to raise_error(ArgumentError)
    end
  end
  let(:key_args) { { name: 'test', curve: :secp256r1, path: ['one'.b], max_cycles: 4 } }
  %i[secp256k1 secp256r1].each do |curve|
    it "encodes #{curve} key plans" do
      plan = management.ecdsa_key_request(**key_args.merge(curve: curve))
      expect(plan.method_name).to eq('ecdsa_public_key')
    end
  end
  [{ name: '' }, { curve: :unknown }, { path: ['text'] }, { path: ['a'.b * 256] },
   { path: ['a'.b] * 256 }, { max_cycles: -1 }].each do |options|
    it "rejects invalid key option #{options.keys} #{options.values.to_s.size}" do
      expect { management.ecdsa_key_request(**key_args.merge(options)) }.to raise_error(ArgumentError)
    end
  end

  it 'does not restart the batch timeout when a worker wait starts late' do
    handle = IcAgent::QueryPool::Handle.new(IcAgent::CallOptions.new) { 1 }
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(start)
    allow(handle).to receive(:now).and_return(start + 2)
    expect(handle.instance_variable_get(:@signal)).not_to receive(:wait)
    result = IcAgent::QueryPool.gather([handle], timeout: 1)
    expect(result.first.fetch(:error)).to be_a(IcAgent::TimeoutError)
  end

  it 'gathers values and errors in input order even when time expires' do
    handles = [1, 2, 3].map { |n| IcAgent::QueryPool::Handle.new(IcAgent::CallOptions.new) { n } }
    handles.last.send(:run)
    handles[1].cancel
    results = IcAgent::QueryPool.gather(handles, timeout: 0)
    expect(results.first.fetch(:error)).to be_a(IcAgent::TimeoutError)
    expect(results[1].fetch(:error)).to be_a(IcAgent::TimeoutError)
    expect(results.last).to eq(index: 2, value: 3)
    handles.first.send(:run)
    expect(handles.first.value).to eq(1)
  end

  let(:schema) { { 'n' => :integer, 'flag' => :boolean, 'text' => :string } }
  def message(text)
    { 'content' => [text], 'tool_calls' => [] }
  end
  it 'parses strict typed JSON' do
    data = { 'n' => 34, 'flag' => false, 'text' => 'read' }
    expect(IcAgent::AI.structured_output(message(JSON.generate(data)), schema: schema)).to eq(data)
  end
  ['null', '{', '{}', '[]', '{"n":1,"flag":false,"text":"x","n":2}', '{"n":"1","flag":true,"text":"s"}',
   '{"n":1,"flag":0,"text":"x"}', '{"n":1,"flag":true,"text":"x","other":0}'].each do |text|
    it "rejects invalid structured output #{text}" do
      expect { IcAgent::AI.structured_output(message(text), schema: schema) }.to raise_error(IcAgent::ProtocolError)
    end
  end
  it 'refuses excess user context before reserving cycles' do
    session = IcAgent::AI::Session.new(nil, model: 'm', max_cycles: 10, max_turns: 2, context_bytes: 1)
    expect { session.prompt('é'.encode('ISO-8859-1')) }.to raise_error(IcAgent::ProtocolError)
    expect { session.prompt('ab') }.to raise_error(IcAgent::ProtocolError)
    expect(session.remaining).to eq(10)
  end
end

RSpec.describe IcAgent::CertifiedAssets::Inventory do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, nil) }
  let(:profile) { :static_site }
  let(:inventory) { described_class.new(agent, canister_id: '2vxsx-fae', profile: profile) }
  let(:row) do
    { 'key' => '/app', 'content_type' => 'text/plain', 'headers' => [],
      'encodings' => [{ 'encoding' => { 'Identity' => nil }, 'sha256' => [1] * 32 }] }
  end

  def respond_to_query(method, *replies)
    schema = inventory.instance_variable_get(:@schema)
    allow(inventory.instance_variable_get(:@reader)).to receive(:query_bytes) do |id, name, data, **|
      expect(id).to eq('2vxsx-fae')
      expect(name).to eq(method)
      args, returns, = schema.fetch(method)
      input = IcAgent::Candid.decode_bytes(data, args).map { |r| r.fetch('value') }
      value = replies.shift
      expect(input).to eq(value.first)
      IcAgent::Candid.encode_bytes([{ type: returns.first, value: value.last }])
    end
  end

  it 'reads the deployed semantic version' do
    version = { 'major' => 1, 'minor' => 1, 'patch' => 0 }
    respond_to_query('version', [[], version])
    expect(inventory.version).to eq(version)
  end

  it 'continues from the last key and preserves encoding digests' do
    respond_to_query('get_asset_details', [[[]], [row]], [[['/app']], []])
    expect(inventory.entries).to eq([row])
  end
  it 'round-trips remote keys independently of local path checks' do
    row['key'] = '/图标@2x.png'
    respond_to_query('get_asset_details', [[[]], [row]], [[[row['key']]], []])
    expect(inventory.entries).to eq([row])
  end

  it 'reads redirects in match order' do
    rule = { 'from' => { 'Exact' => '/old' }, 'to' => '/new', 'status' => 301, 'headers' => [] }
    respond_to_query('get_redirect_rules', [[0], [rule]], [[1], []])
    expect(inventory.redirects).to eq([rule])
  end
  it 'does not accept a repeated cursor' do
    respond_to_query('get_asset_details', [[[]], [row]], [[['/app']], [row]])
    expect { inventory.entries }.to raise_error(IcAgent::ProtocolError)
  end
  it 'rejects a missing digest byte' do
    row['encodings'].first['sha256'].pop
    respond_to_query('get_asset_details', [[[]], [row]])
    expect { inventory.entries }.to raise_error(IcAgent::ProtocolError)
  end
  it 'stops without partial results at the page limit' do
    respond_to_query('get_asset_details', [[[]], [row]])
    expect { inventory.entries(max_pages: 1) }.to raise_error(IcAgent::ProtocolError)
  end
  it 'rejects ambiguous encodings' do
    row['encodings'] *= 2
    respond_to_query('get_asset_details', [[[]], [row]])
    expect { inventory.entries }.to raise_error(IcAgent::ProtocolError)
  end
  it 'hides inventory internals' do
    expect(inventory.inspect).not_to include('2vxsx-fae')
  end
  context 'on legacy assets' do
    let(:profile) { :legacy }
    it 'uses api_version' do
      respond_to_query('api_version', [[], 2])
      expect(inventory.version).to eq(2)
    end
    it 'does not attempt a static site method' do
      expect { inventory.redirects }.to raise_error(IcAgent::ProtocolError)
    end
    it 'keeps legacy remote keys unchanged across offsets' do
      asset = { 'key' => '/图标@2x.png', 'content_type' => 'image/png', 'encodings' => [],
                'max_age' => [], 'headers' => [], 'allow_raw_access' => [], 'is_aliased' => [] }
      respond_to_query('list', [[{ 'start' => [0], 'length' => [500] }], [asset]],
                       [[{ 'start' => [1], 'length' => [500] }], []])
      expect(inventory.entries).to eq([asset])
    end

    it 'reads a legacy list' do
      respond_to_query('list', [[{ 'start' => [0], 'length' => [500] }], []])
      expect(inventory.entries).to be_empty
    end
  end
end

RSpec.describe IcAgent::Candid do
  [0, 1, 1024, 1025, 4096].each do |size|
    it "preserves vectors of #{size} nat32 values" do
      type = described_class::BaseTypes.vec(described_class::BaseTypes.nat32)
      values = (0...size).to_a
      wire = described_class.encode_bytes([{ type: type, value: values }])
      expect(described_class.decode_bytes(wire, [type]).first['value']).to eq(values)
    end
  end
  it 'reads a complete bounded LEB and leaves the rest untouched' do
    pipe = described_class::Pipe.new('8101ff')
    expect(described_class.read_leb(pipe).string.bytes).to eq([129, 1])
    expect(pipe.buffer).to eq('ff')
  end
  it 'limits continuation bytes' do
    pipe = described_class::Pipe.new('80' * 1025)
    expect { described_class.read_leb(pipe) }.to raise_error(IcAgent::ValueError)
  end
end

RSpec.describe 'Bounded service adapters' do
  let(:directory) { IcAgent::PublicCanisters.new(Object.new, network: :ic) }

  it 'requires a matching tool result before continuing and rejects a replayed ID' do
    ai = IcAgent::AI::Client.new(directory, tools: { 'lookup' => [] })
    session = IcAgent::AI::Session.new(ai, model: 'm', max_cycles: 20, max_turns: 3)
    plan = session.prompt('where?')
    call = { 'id' => '1', 'function' => { 'name' => 'lookup', 'arguments' => [] } }
    message = { 'content' => [], 'tool_calls' => [call] }
    allow(directory).to receive(:decode_proxy).and_return('message' => message)
    session.accept(plan, ''.b, spent_cycles: 1)
    expect { session.prompt('next') }.to raise_error(IcAgent::ProtocolError)
    expect { session.tool_results('2' => 'no') }.to raise_error(IcAgent::ProtocolError)
    expect { session.tool_results('1' => "\xFF".b) }.to raise_error(ArgumentError)
    session.tool_results('1' => 'here')
    expect { session.tool_results('1' => 'again') }.to raise_error(IcAgent::ProtocolError)
    plan = session.prompt('next')
    expect { session.accept(plan, ''.b, spent_cycles: 1) }.to raise_error(IcAgent::ProtocolError)
  end

  it 'pages through NNS proposal IDs without reusing the first page' do
    allow(directory).to receive(:proposals).with(before: nil, limit: 2, statuses: []).and_return([{ 'id' => [{ 'id' => 3 }] }])
    allow(directory).to receive(:proposals).with(before: 3, limit: 2, statuses: []).and_return([])
    expect(directory.each_proposal(max_pages: 2, limit: 2).to_a.length).to eq(1)
  end

  it 'checks the asset pair, freshness and upstream errors of advisory rates' do
    request = directory.exchange_rate_request(base: 'ICP', quote: 'USD', max_cycles: 1, timestamp: 125)
    rate = { 'base_asset' => { 'symbol' => 'ICP', 'class' => { 'Cryptocurrency' => nil } },
             'quote_asset' => { 'symbol' => 'USD', 'class' => { 'FiatCurrency' => nil } }, 'timestamp' => 120 }
    allow(directory).to receive(:decode_proxy).and_return({ 'Ok' => rate })
    read = ->(now) { directory.exchange_rate_result(request, ''.b, now: now, max_age: 60) }
    expect(read.call(121).fetch('Ok')).to eq(rate)
    expect { read.call(181) }.to raise_error(IcAgent::ProtocolError)
    expect { read.call(119) }.to raise_error(IcAgent::ProtocolError)
    rate['quote_asset']['symbol'] = 'EUR'
    expect { read.call(120) }.to raise_error(IcAgent::ProtocolError)
    allow(directory).to receive(:decode_proxy).and_return('Err' => { 'Pending' => nil })
    expect(read.call(120)).to have_key('Err')
  end

  it 'decodes subnet counters separately from the certified state tree' do
    management = IcAgent::Standards::Management.new(nil)
    plan = management.proxy_request(:subnet_metrics, { 'subnet_id' => '2vxsx-fae' }, max_cycles: 42)
    type = IcAgent::Interface.new('ic').signature('subnet_metrics').last.first
    counter = type.fields.keys.to_h { |key| [key, 2**80] }
    bytes = IcAgent::Candid.encode_bytes([{ type: type, value: counter }])
    expect(management.subnet_counters(plan, bytes)).to eq(counter)
  end
end

RSpec.describe IcAgent::CertifiedAssets do
  it 'requires exact trusted DID bytes for profile selection' do
    %i[legacy static_site].each do |name|
      source = File.binread(File.expand_path("../../lib/ic_agent/assets/#{name}.did", __dir__))
      expect(described_class::Inventory.profile_for(source)).to eq(name)
      expect { described_class::Inventory.profile_for(source + ' ') }.to raise_error(IcAgent::ProtocolError)
    end
  end

  it 'scopes every recovery journal to a single upload' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'a'), 'abc')
      plan = described_class.diff(dir, manifest: {}, chunk_size: 1)
      journal = { 'canister' => '2vxsx-fae', 'key' => '/a', 'batch' => 4, 'network' => 'ic',
                  'chunk_size' => 1, 'sha256' => Digest::SHA256.hexdigest('abc') }
      resume = lambda do |scope|
        described_class.resume_plan(plan, '/a', network: 'ic', canister_id: '2vxsx-fae', batch: 4,
                                    journal: scope.merge('confirmed' => [0, 1])).to_a
      end
      expect(resume.call(journal)).to eq([2])
      journal.each_key do |key|
        expect { resume.call(journal.merge(key => nil)) }.to raise_error(IcAgent::VerificationError)
      end
    end
  end
end

RSpec.describe 'RPC mainnet request plans' do
  let(:directory) { IcAgent::PublicCanisters.new(Object.new, network: :ic) }

  { solana_token_balance_request: ['getTokenAccountBalance', { address: '1' * 32 }],
    solana_signatures_request: ['getSignaturesForAddress', { address: '1' * 32, before: '1' * 64 }],
    solana_transaction_request: ['getTransaction', { signature: '1' * 64 }],
    evm_transaction_count_request: ['eth_getTransactionCount', { address: '0x' + 'a' * 40, number: 12 }] }.each do |method, (name, args)|
    it "round trips #{name} arguments against the pinned DID" do
      plan = directory.public_send(method, **args, max_cycles: 99)
      expect(plan.method_name).to eq(name)
      service = name.start_with?('eth') ? :evm : :solana
      types = directory.send(:service_signature, service, name).first
      decoded = IcAgent::Candid.decode_bytes(plan.arguments, types, exact_arity: true)
      expect(decoded.first['value'].keys).to eq([service == :evm ? 'EthMainnet' : 'Default'])
      expect(plan.max_cycles).to eq(99)
    end
  end
  [0, 1001, '10'].each do |limit|
    it "rejects invalid Solana pagination #{limit.inspect}" do
      expect { directory.solana_signatures_request(address: '1' * 32, before: '1' * 64, max_cycles: 1, limit: limit) }
        .to raise_error(ArgumentError)
    end
  end
end
