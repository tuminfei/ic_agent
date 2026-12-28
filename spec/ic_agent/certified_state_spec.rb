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
end
