# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::SystemState do
  let(:agent) { instance_double(IcAgent::Agent) }
  let(:id) { 'aaaaa-aa' }

  def tree(fields)
    return fields if fields.is_a?(Array)
    return [3, fields.b] if fields.is_a?(String)

    fields.sort.map { |k, v| [2, k.b, tree(v)] }.reduce { |a, b| [1, a, b] }
  end

  def cert(fields)
    IcAgent::CBOR::Tagged.new(55_799, { 'tree' => tree(fields) })
  end

  it 'uses verified metadata for Actor and never fetches for an invalid explicit DID' do
    callback = described_class.did_metadata(agent)
    expect(agent).to receive(:read_state_raw).once.with(id, [['canister', ''.b, 'metadata', 'candid:service']])
      .and_return(cert('canister' => { '' => { 'metadata' => { 'candid:service' => 'service : { get : () -> () query; }' } } }))
    expect { IcAgent::Actor.new(agent, id, '', metadata: callback) }.to raise_error(IcAgent::ValueError)
    actor = IcAgent::Actor.new(agent, id, metadata: callback)
    expect(actor.did_source).to eq(:metadata)
    expect(agent).to receive(:query_raw).with(id, 'get', '4449444c0000', [], id).and_return([])
    expect(actor.get).to eq([])
  end

  it 'permits legacy fallback only on explicit opt-in and proven absence' do
    allow(agent).to receive(:read_state_raw).and_return(cert([4, 'x'.b * 32]), cert('time' => 'a'), cert('time' => 'a'))
    callback = described_class.did_metadata(agent, allow_legacy: true)
    expect { IcAgent::Actor.new(agent, id, metadata: callback) }.to raise_error(IcAgent::VerificationError)
    expect { described_class.did_metadata(agent).call(id) }.to raise_error(IcAgent::VerificationError)
    expect(agent).to receive(:query_raw).once.and_return([{ 'value' => 'service : {}' }])
    expect(IcAgent::Actor.new(agent, id, metadata: callback).did_source).to eq(:legacy)
  end

  it 'never treats a malformed intermediate leaf as proof of absence' do
    allow(agent).to receive(:read_state_raw).and_return(cert('canister' => 'not a subtree'))
    expect { described_class.did_metadata(agent, allow_legacy: true).call(id) }.to raise_error(IcAgent::VerificationError)
  end

  it 'reads named or packed metrics from a subnet without narrowing cycles' do
    fields = { 'num_canisters' => 2, 'canister_state_bytes' => 1000, 'consumed_cycles_total' => { 0 => 5, 1 => 1 },
               'update_transactions_total' => 3 }
    [fields, fields.values.each_with_index.to_h { |v, i| [i, v] }, fields.merge('num_canisters' => -1)].each do |value|
      bytes = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, value))
      expect(agent).to receive(:read_state_raw).with(an_instance_of(IcAgent::Subnet), [['subnet', ''.b, 'metrics']])
        .and_return(cert('subnet' => { '' => { 'metrics' => bytes } }))
    end
    2.times { expect(described_class.subnet_metrics(agent, id)).to eq(fields.merge('consumed_cycles_total' => 2**64 + 5)) }
    expect { described_class.subnet_metrics(agent, id) }.to raise_error(IcAgent::DecodeError)
  end

  it 'rejects incomplete node lists and invalid domains' do
    node = { 'domain' => 'a.example', 'ipv6_address' => '2001:db8::1' }
    responses = [node, node.merge('domain' => 'a.example/path'), [4, 'x'.b * 32]].map do |entry|
      cert('api_boundary_nodes' => { 'n' => entry })
    end
    allow(agent).to receive(:read_state_raw).with(id, [['api_boundary_nodes']]).and_return(*responses)
    expect(described_class.api_boundary_nodes(agent, id).first.fetch('domain')).to eq('a.example')
    2.times { expect { described_class.api_boundary_nodes(agent, id) }.to raise_error(IcAgent::VerificationError) }
  end

  describe 'certified subnet discovery' do
    let(:root) { IcAgent::IC_ROOT_KEY }
    let(:sid) { OpenSSL::Digest::SHA224.digest(root) + "\x02".b }
    let(:principal) { IcAgent::Principal.new(bytes: sid) }
    let(:ranges) { IcAgent::CBOR.encode([['a'.b, 'c'.b]]) }
    let(:current) { cert('canister_ranges' => { sid => { 'a' => ranges } }, 'time' => "\x01") }

    before do
      allow(agent).to receive(:clone).with(freeze: false).and_return(agent)
      allow(agent).to receive(:root_key).and_return(root)
    end

    it 'accepts both inclusive boundaries and rejects a migrated target' do
      allow(agent).to receive(:read_state_raw).and_return(current)
      %w[a c].each do |byte|
        info = described_class.subnet_for_canister(agent, IcAgent::Principal.new(bytes: byte.b).to_str)
        expect([info.id, info.public_key, info.timestamp_ns]).to eq([principal.to_str, root, 1])
      end
      expect { described_class.subnet_for_canister(agent, id) }.to raise_error(IcAgent::VerificationError, /outside/)
    end

    it 'keeps self-reported ranges out of canister routing decisions' do
      parent = cert('time' => "\x01", 'subnet' => { sid => { 'public_key' => 'key'.b, 'canister_ranges' => ranges } })
      own = IcAgent::CBOR.encode([['d'.b, 'f'.b]])
      child = cert('canister_ranges' => { sid => { 'd' => own } }, 'time' => "\x02")
      child.value['delegation'] = { 'subnet_id' => sid, 'certificate' => IcAgent::CBOR.encode(parent) }
      allow(agent).to receive(:read_state_raw).and_return(child)
      expect(described_class.subnet_info(agent, principal).range_source).to eq(:subnet)
      lookup = ->(v) { described_class.subnet_for_canister(agent, IcAgent::Principal.new(bytes: v.b).to_str) }
      expect(lookup.call('a').range_source).to eq(:root)
      expect { lookup.call('d') }.to raise_error(IcAgent::VerificationError, /outside/)
    end

    it 'checks each shard against its label and rejects empty or overlapping shards' do
      block = ->(lo, hi) { IcAgent::CBOR.encode([[lo.b, hi.b]]) }
      second = block.call('d', 'e')
      replies = [{ 'a' => ranges, 'd' => second },
                 { 'a' => ranges, 'd' => IcAgent::CBOR.encode([]) },
                 { 'a' => ranges, 'c' => second },
                 { 'a' => ranges, 'c' => block.call('c', 'e') }].map do |shards|
        cert('canister_ranges' => { sid => shards }, 'time' => "\x01")
      end
      allow(agent).to receive(:read_state_raw).and_return(*replies)
      info = described_class.subnet_info(agent, principal)
      expect(info.ranges.flatten.map(&:bytes)).to eq(%w[a c d e])
      3.times { expect { described_class.subnet_info(agent, principal) }.to raise_error(IcAgent::VerificationError) }
    end

    it 'supports zero-length range bounds and rejects oversized principals' do
      replies = [29, 30].map do |size|
        list = IcAgent::CBOR::Tagged.new(55_799, [[''.b, 'z'.b * size]])
        cert('subnet' => { sid => { 'canister_ranges' => IcAgent::CBOR.encode(list) } }, 'time' => "\x01")
      end
      allow(agent).to receive(:read_state_raw).and_return(*replies)
      expect(described_class.subnet_info(agent, principal).ranges.first.first.bytes).to be_empty
      expect { described_class.subnet_info(agent, principal) }.to raise_error(IcAgent::VerificationError)
    end

    it 'reads the legacy form and rejects incomplete and malformed shards' do
      old = cert('subnet' => { sid => { 'canister_ranges' => ranges } }, 'time' => "\x01")
      cut = cert('canister_ranges' => { sid => [4, 'x'.b * 32] })
      bad = cert('canister_ranges' => { sid => { 'a' => IcAgent::CBOR.encode([['c'.b, 'a'.b]]) } })
      allow(agent).to receive(:read_state_raw).and_return(old, cut, bad, cert('time' => 'a'))
      expect(described_class.subnet_info(agent, principal).ranges.first.map(&:bytes)).to eq(%w[a c])
      expect { described_class.subnet_info(agent, principal) }.to raise_error(IcAgent::VerificationError, /Incomplete/)
      expect { described_class.subnet_info(agent, principal) }.to raise_error(IcAgent::VerificationError, /Invalid/)
      expect { described_class.subnet_info(agent, principal) }.to raise_error(IcAgent::VerificationError, /No certified/)
    end
  end
end

RSpec.describe 'Root subnet directory' do
  let(:agent) { instance_double(IcAgent::Agent, root_key: 'test'.b) }
  let(:root) { OpenSSL::Digest.digest('SHA224', 'test') + "\x02".b }
  let(:id) { IcAgent::Principal.new(bytes: root).to_str }
  let(:state) { IcAgent::SystemState }

  def directory(branch)
    cert = IcAgent::CBOR::Tagged.new(55_799, { 'tree' => [2, 'subnet'.b, branch] })
    expect(agent).to receive(:read_state_raw).with(an_instance_of(IcAgent::Subnet), [['subnet']], max_bytes: 4 << 20, max_items: 131_072, root_only: true)
      .once.and_return(cert)
  end

  it 'bounds the response before decoding a certificate' do
    client = instance_double(IcAgent::Client)
    reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    expect(client).to receive(:read_state).once.and_return('x'.b * ((4 << 20) + 1))
    expect { state.subnets(reader) }.to raise_error(IcAgent::VerificationError, /budget/)
  end

  it 'bounds nested directory items independently of the envelope size' do
    client = instance_double(IcAgent::Client)
    reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    body = IcAgent::CBOR.encode('tree' => [2, 'subnet'.b, [2, root, Array.new(131_073, 0)]])
    envelope = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'certificate' => body }))
    expect(envelope.bytesize).to be < (4 << 20)
    expect(client).to receive(:read_state).once.and_return(envelope)
    expect(reader).not_to receive(:verify)
    expect { state.subnets(reader) }.to raise_error(IcAgent::DecodeError)
  end

  it 'rejects a delegated directory before traversing a parent certificate' do
    client = instance_double(IcAgent::Client)
    reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    body = IcAgent::CBOR.encode('delegation' => { 'certificate' => 'unexpected'.b })
    envelope = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'certificate' => body }))
    expect(client).to receive(:read_state).once.and_return(envelope)
    expect(reader).not_to receive(:verify)
    expect { state.subnets(reader) }.to raise_error(IcAgent::VerificationError, /Delegated/)
  end

  it 'counts all CBOR items across sibling branches' do
    wire = IcAgent::CBOR.encode([[0], [1]])
    expect(IcAgent::CBOR.decode(wire, max_items: 5)).to eq([[0], [1]])
    expect { IcAgent::CBOR.decode(wire, max_items: 4) }.to raise_error(IcAgent::CBOR::MalformedFormatError)
    expect { IcAgent::CBOR.decode(wire, max_items: -1) }.to raise_error(ArgumentError)
  end

  it 'rejects missing root, duplicate IDs and pruned labels' do
    item = [2, root, [0]]
    [[2, 'bad', [0]], [1, item, item], [1, item, [4, 'x' * 32]]].each do |branch|
      directory(branch)
      expect { state.subnets(agent) }.to raise_error(IcAgent::VerificationError)
    end
  end

  it 'distinguishes known, absent, unknown and incomplete types' do
    %w[application verified_application system cloud_engine].each do |kind|
      directory([2, root, [2, 'type', [3, kind]]])
      expect(state.subnet_type(agent, id)).to eq(kind)
    end
    directory([2, root, [0]])
    expect(state.subnet_type(agent, id)).to be_nil
    [[4, 'x' * 32], [2, 'type', [3, 'future']]].each do |fields|
      directory([2, root, fields])
      expect { state.subnet_type(agent, id) }.to raise_error(IcAgent::VerificationError)
    end
  end
end
