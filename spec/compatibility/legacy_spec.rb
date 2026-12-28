require 'spec_helper'
require 'json'

RSpec.describe 'ic_agent 0.2.1 public contracts' do
  let(:fixture) { JSON.parse(File.read(File.expand_path('../fixtures/legacy/0.2.1.json', __dir__))) }
  let(:identity) { IcAgent::Identity.new('', 'ed25519', true) }
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(identity, client, nil, 300, IcAgent::IC_ROOT_KEY, verify_query_signatures: false) }

  it 'round trips management and anonymous principal bytes' do
    fixture.fetch('principals').each do |text, hex|
      principal = IcAgent::Principal.from_str(text)
      expect(principal.bytes).to eql([hex].pack('H*'))
      expect(principal.len).to eql(hex.size / 2)
      expect(IcAgent::Principal.from_hex(hex).to_str).to eql(text)
    end
  end

  it 'retains anonymous identity and positional constructor behavior' do
    allow(Time).to receive(:now).and_return(Time.at(fixture.fetch('clock_seconds')))
    expect(agent.get_principal.to_s).to eql('2vxsx-fae')
    expect(identity.sign('fixture'.b)).to eql([nil, nil])
    expect(agent.get_expiry_date).to eql(fixture.fetch('expiry_ns'))
  end

  it 'replays historical hex and string-keyed decoded values' do
    fixture.fetch('candid').each do |type, value, hex|
      args = [{ type: IcAgent::Candid::BaseTypes.public_send(type), value: value }]
      expect(IcAgent::Candid.encode(args)).to eql(hex)
      expect(IcAgent::Candid.decode(hex)).to eql([{ 'type' => type, 'value' => value }])
    end
  end

  it 'keeps the effective route distinct from the signed canister id' do
    allow(Time).to receive(:now).and_return(Time.at(fixture.fetch('clock_seconds')))
    expect(client).to receive(:query).with('2vxsx-fae', kind_of(String)) do |_, data|
      content = IcAgent::CBOR.decode(data).fetch('content')
      expect(content).to eq('request_type' => 'query', 'sender' => "\x04".b,
        'canister_id' => ''.b, 'method_name' => 'name', 'arg' => "DIDL\0\0".b,
        'ingress_expiry' => fixture.fetch('expiry_ns'))
      "\xd9\xd9\xf7".b + IcAgent::CBOR.encode({ 'status' => 'replied', 'reply' => { 'arg' => 'raw'.b } })
    end
    expect(agent.query_raw('aaaaa-aa', 'name', '4449444c0000', nil, '2vxsx-fae')).to eql('raw'.b)
  end

  it 'rejects malformed Candid before returning values' do
    expect { IcAgent::Candid.decode('') }.to raise_error(IcAgent::ValueError, /prefix/)
  end

  it 'rejects an extra canister argument before dispatch' do
    actor = IcAgent::Canister.new(instance_double(IcAgent::Agent), 'aaaaa-aa',
      "service : {\n  legacy_name : () -> (text) query;\n}")
    expect { actor.legacy_name(1) }.to raise_error(ArgumentError, 'Arguments length not match')
  end

  it 'preserves the historical SyetemState spelling and integer result' do
    state = fixture.fetch('state')
    path = state.fetch('path')
    tree = [2, path.first, [3, [state.fetch('leaf_hex')].pack('H*')]]
    cert = Struct.new(:value).new({ 'tree' => tree })
    expect(agent).to receive(:read_state_raw).with('aaaaa-aa', [path]).and_return(cert)
    expect(IcAgent::SyetemState.time(agent, 'aaaaa-aa')).to eql(state.fetch('value'))
  end
end
