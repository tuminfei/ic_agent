require 'spec_helper'

describe IcAgent::Agent do
  let(:client) { instance_double(IcAgent::Client) }
  let(:id) { 'gvbup-jyaaa-aaaah-qcdwa-cai' }
  let(:identity) { IcAgent::Identity.new('', 'ed25519', true) }
  let(:agent) { described_class.new(identity, client, verify_query_signatures: false) }

  it 'decodes a tagged query reply through the real CBOR and Candid codecs' do
    bytes = ['4449444c000171085854432054657374'].pack('H*')
    reply = { 'status' => 'replied', 'reply' => { 'arg' => bytes } }
    expect(client).to receive(:query).with(id, kind_of(String)).and_return(
      "\xd9\xd9\xf7".b + IcAgent::CBOR.encode(reply)
    )
    expect(agent.query_raw(id, 'name', '4449444c0000')).to eq(
      [{ 'type' => 'text', 'value' => 'XTC Test' }]
    )
  end

  it 'submits transfer only to a double and polls the same request id' do
    params = [
      { type: IcAgent::Candid::BaseTypes.principal, value: 'aaaaa-aa' },
      { type: IcAgent::Candid::BaseTypes.nat, value: 10_000_000_000 }
    ]
    request_id = nil
    expect(client).to receive(:call).once do |target, rid, data|
      expect(target).to eq(id)
      expect(IcAgent::CBOR.decode(data).fetch('content').fetch('method_name')).to eq('transfer')
      request_id = rid
    end
    expect(agent).to receive(:poll).once do |target, rid|
      expect([target, rid]).to eq([id, request_id])
      ['replied', 'local receipt'.b]
    end
    expect(agent.update_raw(id, 'transfer', IcAgent::Candid.encode(params))).to eq('local receipt')
  end

  it 'routes a state response through verification and propagates rejection' do
    cert = "\xd9\xd9\xf7".b + IcAgent::CBOR.encode({ 'tree' => [0] })
    body = "\xd9\xd9\xf7".b + IcAgent::CBOR.encode({ 'certificate' => cert })
    expect(client).to receive(:read_state).with(id, kind_of(String)).and_return(body)
    expect(agent).to receive(:verify).with(kind_of(IcAgent::CBOR::Tagged), id).and_return(false)
    expect { agent.read_state_raw(id, [['time']]) }.to raise_error(IcAgent::VerificationError)
  end
end

RSpec.describe 'Observed verification failures' do
  let(:client) { instance_double(IcAgent::Client) }
  let(:metrics) { IcAgent::Metrics.new }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client, observer: metrics) }
  let(:id) { '2vxsx-fae' }

  it 'records rejected proofs without changing verification' do
    cert = "\xd9\xd9\xf7".b + IcAgent::CBOR.encode({ 'tree' => [0] })
    body = "\xd9\xd9\xf7".b + IcAgent::CBOR.encode({ 'certificate' => cert })
    allow(client).to receive(:read_state).and_return(body)
    allow(agent).to receive(:verify).and_raise(IcAgent::VerificationError)
    expect { agent.read_state_raw(id, [['time']]) }.to raise_error(IcAgent::VerificationError)
    expect(metrics.snapshot.fetch(:verify_state)[:failed]).to eq(1)
    expect(metrics.snapshot.fetch(:sign)[:count]).to eq(1)
  end

  it 'retains query verification errors when measuring signatures' do
    allow(client).to receive(:query).and_return("\xd9\xd9\xf7".b + IcAgent::CBOR.encode({ 'signatures' => [] }))
    allow(agent).to receive(:read_state_raw).and_return({})
    allow(agent).to receive(:certification).and_return(double.tap { |verifier|
      allow(verifier).to receive(:verify_query!).and_raise(IcAgent::VerificationError)
    })
    expect { agent.query_raw(id, 'get', '4449444c0000') }.to raise_error(IcAgent::VerificationError)
    expect(metrics.snapshot.fetch(:verify_query)[:failed]).to eq(1)
  end
end
