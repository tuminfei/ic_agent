# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Public clients for 1.11' do
  let(:agent) { double('query only') }
  let(:directory) { IcAgent::PublicCanisters.new(agent, network: :ic) }
  let(:btc) { directory.bitcoin(network: :mainnet) }
  let(:address) { '1BoatSLRHtKNngkdXEeobR76b53LETtpyT' }
  let(:page) do
    { 'tip_height' => 20, 'tip_block_hash' => [0] * 32, 'next_page' => [],
      'utxos' => [{ 'height' => 10, 'value' => 42, 'outpoint' => { 'txid' => [1] * 32, 'vout' => 0 } }] }
  end

  def answer(value)
    [{ 'value' => value }]
  end

  it 'uses mainnet query methods only and checks network and address' do
    expect { directory.bitcoin(network: :testnet) }.to raise_error(ArgumentError)
    expect { btc.balance(address: 'bad') }.to raise_error(ArgumentError)
    id = 'ghsi2-tqaaa-aaaan-aaaca-cai'
    expect(agent).to receive(:query_raw).with(id, 'bitcoin_get_balance_query', anything, anything, id).and_return(answer(42))
    expect(btc.balance(address: address)).to eq(42)
    next_page = page.merge('next_page' => [[1]])
    expect(agent).to receive(:query_raw).twice.and_return(answer(next_page), answer(page.merge('utxos' => [])))
    rows = btc.utxos(address: address)
    expect(rows).to eq(page['utxos'])
    rows.first['label'] = 'local'
    expect(rows.first.fetch('outpoint').fetch('txid')).not_to be_frozen
  end

  it 'binds a frozen snapshot to the original address across pages' do
    mutable = address.dup
    expect(agent).to receive(:query_raw).twice do
      if mutable == address
        mutable.replace('changed')
        answer(page.merge('next_page' => [[1]]))
      else
        answer(page.merge('utxos' => []))
      end
    end
    snapshot = btc.snapshot(address: mutable)
    expect(snapshot.fetch(:address)).to eq(address)
    expect(snapshot.fetch(:outputs).first).to be_frozen
  end

  it 'rejects repeated outpoints, changing tips and exhausted page budgets' do
    next_page = page.merge('next_page' => [[1]])
    allow(agent).to receive(:query_raw).and_return(answer(next_page))
    expect { btc.utxos(address: address) }.to raise_error(IcAgent::ProtocolError, /outpoint/)
    expect { btc.utxos(address: address, max_pages: 1) }.to raise_error(IcAgent::ProtocolError, /page limit/)
    allow(agent).to receive(:query_raw).and_return(answer(next_page), answer(page.merge('tip_height' => 21)))
    expect { btc.utxos(address: address) }.to raise_error(IcAgent::ProtocolError, /tip/)
  end

  it 'preserves RPC routing and decodes without dispatch' do
    plans = [directory.bitcoin_headers_request(from: 1, to: 2, max_cycles: 1),
             directory.solana_balance_request(address: '1' * 32, max_cycles: 1),
             directory.solana_status_request(signature: '1' * 64, max_cycles: 1),
             directory.evm_block_request(number: 1, max_cycles: 1),
             directory.evm_receipt_request(hash: '0x' + '0' * 64, max_cycles: 1)]
    expect(plans.map(&:method_name)).to eq(%w[bitcoin_get_block_headers getBalance getSignatureStatuses eth_getBlockByNumber eth_getTransactionReceipt])
    fees = directory.bitcoin_fees_request(max_cycles: 1)
    types = IcAgent::Candid::BaseTypes
    wire = IcAgent::Candid.encode_bytes([{ type: types.vec(types.nat64), value: [10, 20] }])
    expect(directory.decode_proxy(fees, wire)).to eq([10, 20])
    extra = IcAgent::Candid.encode_bytes([{ type: types.vec(types.nat64), value: [10] }, { type: types.bool, value: false }])
    expect { directory.decode_proxy(fees, extra) }.to raise_error(IcAgent::DecodeError)
    expect(IcAgent::Candid.decode_bytes(extra, [types.vec(types.nat64)]).size).to eq(1)
    expect { directory.decode_proxy(fees.with(canister: 'aaaaa-aa'), wire) }.to raise_error(ArgumentError)
    expect { directory.solana_status_request(signature: 'bad', max_cycles: 1) }.to raise_error(ArgumentError)
  end

  it 'checks proposal order, bounded pages and SNS reads' do
    rows = [7, 5].map { |id| { 'id' => [{ 'id' => id }] } }
    allow(agent).to receive(:query_raw).and_return(answer('proposal_info' => rows), answer('instances' => []),
                                                  answer('proposal_info' => rows.reverse))
    expect(directory.proposals(before: 8, limit: 2)).to eq(rows)
    expect(directory.deployed_snses).to eq([])
    expect { directory.proposals }.to raise_error(IcAgent::ProtocolError)
    allow(agent).to receive(:query_raw).and_return(answer('proposal_info' => [{ 'id' => [] }]))
    expect { directory.proposals }.to raise_error(IcAgent::ProtocolError)
  end

  it 'prepares management proxy inputs, validates limits and reads wallet balances' do
    management = IcAgent::Standards::Management.new(agent)
    plan = management.proxy_request(:subnet_metrics, { 'subnet_id' => 'aaaaa-aa' }, max_cycles: 1)
    expect(plan.arguments).to start_with('DIDL')
    expect { management.proxy_request(:http_request, {}, max_cycles: 1) }.to raise_error(ArgumentError)
    expect { management.proxy_request(:sign_with_ecdsa, { 'message_hash' => [] }, max_cycles: 1) }.to raise_error(ArgumentError)
    expect(IcAgent::Standards::Management.log_memory_limit(4096)).to eq(4096)
    expect { IcAgent::Standards::Management.log_memory_limit(1) }.to raise_error(ArgumentError)
    expect(agent).to receive(:query_raw).and_return(answer('amount' => 42))
    expect(IcAgent::Standards::CyclesWallet.new(agent, 'aaaaa-aa').balance).to eq(42)
  end

  it 'validates tool names, arguments, cost and deadline without executing a tool' do
    client = IcAgent::AI::Client.new(directory, tools: { 'weather' => ['city'] })
    plan = client.chat(messages: [{ 'user' => { 'content' => 'secret' } }], model: 'test', max_cycles: 10)
    expect(plan.inspect).not_to include('secret')
    expect(plan.to_s).to eq(plan.inspect)
    expect("#{plan}").not_to include('secret')
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
    type = directory.send(:service_signature, :llm, 'v1_chat')[1].first
    fn = { 'name' => 'weather', 'arguments' => [{ 'name' => 'city', 'value' => 'Tokyo' }] }
    message = { 'content' => [], 'tool_calls' => [{ 'id' => 'id', 'function' => fn }] }
    encode = -> { IcAgent::Candid.encode_bytes([{ type: type, value: { 'message' => message } }]) }
    expect(client.decode(plan, encode.call, spent_cycles: 1, deadline: deadline)).to eq(message)
    expect { client.decode(plan, encode.call, spent_cycles: 11, deadline: deadline) }.to raise_error(ArgumentError)
    expect { client.decode(plan, encode.call, spent_cycles: 1, deadline: 0) }.to raise_error(IcAgent::TimeoutError)
    fn['name'] = 'transfer'
    expect { client.decode(plan, encode.call, spent_cycles: 1, deadline: deadline) }.to raise_error(IcAgent::ProtocolError)
  end
end

RSpec.describe IcAgent::QueryPool do
  it 'preserves input order and reports completion indices, deadline and cancellation' do
    pool = described_class.new(concurrency: 2, capacity: 3)
    barrier = Queue.new
    slow = pool.send(:schedule, IcAgent::CallOptions.new) { barrier.pop }
    fast = pool.send(:schedule, IcAgent::CallOptions.new) { 2 }
    expect(described_class.wait_any([slow, fast], timeout: 1)).to eq([1, fast])
    expect { described_class.wait_all([slow], timeout: 0) }.to raise_error(IcAgent::TimeoutError)
    expect(described_class.cancel_all([slow])).to eq([true])
    expect(described_class.wait_all([slow, fast])).to eq([slow, fast])
    expect(fast.value).to eq(2)
    expect { slow.value }.to raise_error(IcAgent::TimeoutError)
    expect(pool.stats[:capacity]).to eq(3)
  ensure
    barrier << true
    pool.close
  end
end

RSpec.describe 'Certified CMC rate' do
  it 'binds the query projection to the signed Candid bytes and enforces data age' do
    now = 1_800_000_000
    allow(Time).to receive(:now).and_return(Time.at(now))
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, nil)
    directory = IcAgent::PublicCanisters.new(agent, network: :ic)
    id = directory.system.fetch(:cmc).fetch('canister')
    data = { 'timestamp_seconds' => now - 60, 'xdr_permyriad_per_icp' => 42_000 }
    types = IcAgent::Candid::BaseTypes
    rate = types.record('timestamp_seconds' => types.nat64, 'xdr_permyriad_per_icp' => types.nat64)
    bytes = IcAgent::Candid.encode_bytes([{ type: rate, value: data }])
    tree = [2, 'ICP_XDR_CONVERSION_RATE'.b, [3, bytes]]
    secret = 12345
    key = [IcAgent::BLS_DER_PREFIX + BLS.get_public_key(secret, key_type: :g2).to_hex(compressed: true)].pack('H*')
    verifier = IcAgent::Certification.new(key, clock: -> { now * 10**9 })
    allow(agent).to receive(:certification).and_return(verifier)
    proof = [1, [2, 'canister'.b, [2, IcAgent::Principal.from_str(id).bytes, [2, 'certified_data'.b,
             [3, IcAgent::Certificate.reconstruct(tree)]]]], [2, 'time'.b, [3, LEB128.encode_unsigned(now * 10**9).string.b]]]
    msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(proof).unpack1('H*')
    signature = [BLS.sign(msg, secret, sig_type: :g1).to_hex(compressed: true)].pack('H*')
    cert = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'tree' => proof, 'signature' => signature }))
    result = { 'data' => data, 'certificate' => cert.bytes, 'hash_tree' => IcAgent::CBOR.encode(tree).bytes }
    allow(agent).to receive(:query_raw).with(id, 'get_icp_xdr_conversion_rate', anything, anything, id).and_return([{ 'value' => result }])
    expect(directory.certified_icp_rate).to eq(data)
    expect { directory.certified_icp_rate(max_age: 10) }.to raise_error(IcAgent::VerificationError)
    original_tree = result['hash_tree']
    [[99], [4, 'short'.b], [2, 'text', [0]]].each do |bad|
      result['hash_tree'] = IcAgent::CBOR.encode(bad).bytes
      expect { directory.certified_icp_rate }.to raise_error(IcAgent::VerificationError)
    end
    result['hash_tree'] = original_tree
    result['data'] = data.merge('xdr_permyriad_per_icp' => 1)
    expect { directory.certified_icp_rate }.to raise_error(IcAgent::VerificationError)
  end
end

RSpec.describe 'Management canister plans' do
  it 'encodes the full HTTP and threshold P-256 arguments for an application proxy' do
    management = IcAgent::Standards::Management.new(nil)
    common = { 'url' => 'https://example.invalid', 'method' => { 'get' => nil }, 'headers' => [],
               'body' => [], 'transform' => [], 'max_response_bytes' => [1024] }
    key = { 'key_id' => { 'curve' => { 'secp256r1' => nil }, 'name' => 'test' }, 'derivation_path' => [] }
    {
      'http_request' => common.merge('is_replicated' => [], 'pricing_version' => [2]),
      'flexible_http_request' => common.merge('replication' => []),
      'ecdsa_public_key' => key.merge('canister_id' => []),
      'sign_with_ecdsa' => key.merge('message_hash' => [0] * 32)
    }.each do |name, values|
      plan = management.proxy_request(name, values, max_cycles: 10)
      types = IcAgent::Interface.new('ic').signature(name)[1]
      expect(IcAgent::Candid.decode_bytes(plan.arguments, types).first.fetch('value')).to eq(values)
      expect(plan.inspect).not_to include('example.invalid')
      expect("#{plan}").to eq(plan.inspect)
      expect { management.call(name, values) }.to raise_error(IcAgent::ProtocolError)
    end
  end
end

RSpec.describe 'Proxy response semantics' do
  it 'preserves XRC errors and disagreeing Ethereum providers' do
    directory = IcAgent::PublicCanisters.new(nil, network: :ic)
    xrc = directory.exchange_rate_request(base: 'BTC', quote: 'USD', max_cycles: 10)
    logs = directory.evm_logs_request(address: '0x' + 'a' * 40, from: 5, to: 6, max_cycles: 10)
    partial = { 'Inconsistent' => [
      { '_0_' => { 'EthMainnet' => { 'PublicNode' => nil } }, '_1_' => { 'Ok' => [] } },
      { '_0_' => { 'EthMainnet' => { 'Ankr' => nil } }, '_1_' => { 'Err' => { 'ProviderError' => { 'NoPermission' => nil } } } }
    ] }
    [[xrc, :xrc, { 'Err' => { 'Pending' => nil } }], [logs, :evm, partial]].each do |request, service, result|
      inputs, outputs = directory.send(:service_signature, service, request.method_name)
      expect(IcAgent::Candid.decode_bytes(request.arguments, inputs).size).to eq(inputs.size)
      bytes = IcAgent::Candid.encode_bytes([{ type: outputs.first, value: result }])
      expect(directory.decode_proxy(request, bytes)).to eq(result)
    end
  end
end

RSpec.describe 'Review regressions' do
  it 'validates every handle before cancelling any work or invoking an actor method' do
    client = double('no dispatch')
    actor = IcAgent::Actor.new(client, 'aaaaa-aa', 'service : { cancel: () -> (nat) }')
    expect(client).not_to receive(:update_raw)
    handle = IcAgent::QueryPool::Handle.new(IcAgent::CallOptions.new) { 1 }
    [[handle, actor], [handle, nil], [handle, handle]].each do |items|
      expect { IcAgent::QueryPool.cancel_all(items) }.to raise_error(ArgumentError)
    end
    expect(handle.cancel).to be(true)
  end

  it 'never treats invalid persisted positions as initial sync' do
    ledger = IcAgent::Standards::Ledger.new(nil, 'aaaaa-aa')
    expect(ledger).not_to receive(:certified_blocks)
    position = { 'ledger' => 'aaaaa-aa', 'index' => 1, 'hash' => 'a' * 64 }
    [false, {}, position.merge('ledger' => '2vxsx-fae'), position.merge('index' => 1.0),
     position.merge('hash' => 'bad')].each do |bad|
      expect { ledger.certified_since(bad, count: 1) }.to raise_error(IcAgent::VerificationError)
    end
  end

  it 'gives legacy adapters an independent return type array on each call' do
    client = double('legacy')
    allow(client).to receive(:query_raw) do |_id, _method, _hex, types, _route|
      expect(types.size).to eq(1)
      types.clear
      [{ 'value' => 42 }]
    end
    ledger = IcAgent::Standards::Ledger.new(client, 'aaaaa-aa')
    2.times { expect(ledger.fee).to eq(42) }
  end
end
