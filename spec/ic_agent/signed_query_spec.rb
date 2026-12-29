# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::SignedQuery do
  let(:id) { 'ryjl3-tyaaa-aaaaa-aaaba-cai' }
  let(:identity) { IcAgent::Identity.new }
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(identity, client) }
  let(:payload) { 'local payload'.b }
  let(:signed) { agent.sign_query(id, 'echo', payload) }
  let(:expected) do
    { canister_id: id, sender: identity.sender.to_str, method_name: 'echo',
      request_id: signed.request_id, argument_hash: Digest::SHA256.digest(payload) }
  end

  it 'inspects the immutable envelope without disclosing the payload' do
    wire = signed.to_bytes
    expect(wire).to be_frozen
    other = agent.inspect_signed_query(wire, **expected)
    expect([other.method_name, other.sender, other.canister_id]).to eq(['echo', identity.sender.to_str, id])
    expect(other.argument_hash).to eq(expected[:argument_hash])
    expect(other.inspect + other.to_s).not_to include('local payload')
    expect { agent.sign_query('aaaaa-aa', 'echo', payload) }.to raise_error(ArgumentError)
    expect { agent.sign_query(id, 'echo', 'text') }.to raise_error(ArgumentError)
    expect { IcAgent::Agent.new(IcAgent::Identity.anonymous, client).sign_query(id, 'echo', payload) }
      .to raise_error(ArgumentError)
  end

  it 'requires every caller expectation and rejects expired, malformed or modified messages locally' do
    expect(client).not_to receive(:query)
    expected.each_key do |key|
      expect { agent.query_signed(signed.to_bytes, **expected.merge(key => 'other')) }
        .to raise_error(IcAgent::VerificationError)
    end
    %w[sender_sig request_type nonce].each do |name|
      map = IcAgent::CBOR.decode(signed.to_bytes)
      if name == 'sender_sig'
        map[name] = 'x'.b * 64
      else
        map['content'][name] = 'call'
      end
      expect { agent.query_signed(IcAgent::CBOR.encode(map), **expected) }.to raise_error(IcAgent::VerificationError)
    end
    expect { agent.query_signed(payload, **expected) }.to raise_error(IcAgent::VerificationError) do |e|
      expect(e.cause).to be_nil
      expect(e.message).not_to include(payload)
    end
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :nanosecond).and_return(signed.ingress_expiry)
    expect { agent.query_signed(signed.to_bytes, **expected) }.to raise_error(IcAgent::VerificationError)
  end

  it 'uses the shortest delegation expiry and checks the target' do
    leaf = IcAgent::Identity.new
    data = { 'pubkey' => leaf.der_pubkey, 'expiration' => (Time.now.to_i + 60) * 10**9,
             'targets' => [IcAgent::Principal.from_str(id).bytes], 'permissions' => 'queries' }
    signature = identity.sign("\x1Aic-request-auth-delegation".b + IcAgent::Utils.to_request_id(data)).last
    chain = { 'publicKey' => identity.der_pubkey, 'delegations' => [{ 'delegation' => data, 'signature' => signature }] }
    delegated = IcAgent::Agent.new(IcAgent::DelegateIdentity.new(leaf, chain), client)
    query = delegated.sign_query(id, 'echo', payload)
    expect(query.ingress_expiry).to eq(data['expiration'])
    expect(delegated.sign_request_status(id, Random.bytes(32)).ingress_expiry).to eq(data['expiration'])
    expect { delegated.sign_update(id, 'echo', payload) }.to raise_error(IcAgent::VerificationError)
    expect { delegated.sign_query('2vxsx-fae', 'echo', payload) }.to raise_error(IcAgent::VerificationError)
    wire = IcAgent::CBOR.decode(query.to_bytes)
    wire['sender_delegation'].first['signature'] = 'bad'.b
    expect { agent.query_signed(IcAgent::CBOR.encode(wire), **expected.merge(request_id: query.request_id)) }
      .to raise_error(IcAgent::VerificationError)
  end

  it 'requires a verified reply even when another agent created the request' do
    other = IcAgent::Agent.new(identity, client, verify_query_signatures: false)
    expect { other.query_signed(signed.to_bytes, **expected) }.to raise_error(IcAgent::VerificationError)
    expect(client).to receive(:query).once.and_return(IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, {})))
    expect { agent.query_signed(signed.to_bytes, **expected) }.to raise_error(IcAgent::VerificationError) do |e|
      expect(e.request_id).to eq(signed.request_id)
    end
  end

  it 'expires while waiting for a pooled socket and preserves the ID' do
    pool = IcAgent::PersistentTransport.new('http://127.0.0.1:1', size: 1)
    slots = pool.instance_variable_get(:@slots)
    held = slots.pop
    reader = IcAgent::Agent.new(identity, IcAgent::Client.new(transport: pool))
    expect(pool).not_to receive(:connect)
    allow(slots).to receive(:pop).and_call_original
    expect(slots).to receive(:pop).with(timeout: 0.05).once do
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :nanosecond).and_return(signed.ingress_expiry)
      nil
    end
    expect { reader.query_signed(signed.to_bytes, **expected) }.to raise_error(IcAgent::TimeoutError) do |error|
      expect(error.request_id).to eq(signed.request_id)
    end
  ensure
    slots << held
    pool.close
  end

  it 'checks the remaining lifetime before retrying' do
    transport = instance_double(IcAgent::HttpTransport)
    reader = IcAgent::Agent.new(identity, IcAgent::Client.new(transport: transport, read_retries: 1))
    expect(transport).to receive(:request).once do
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :nanosecond).and_return(signed.ingress_expiry)
      IcAgent::HttpTransport::Response.new(503, {}, ''.b)
    end
    expect { reader.query_signed(signed.to_bytes, **expected) }.to raise_error(IcAgent::TimeoutError)
  end

  it 'pins the sender before invoking an external signer' do
    key = identity
    agent.identity = IcAgent::ExternalIdentity.new(key.der_pubkey) do |message|
      agent.identity = IcAgent::Identity.new
      key.sign(message).last
    end
    expect(agent.sign_query(id, 'echo', payload).sender).to eq(key.sender.to_str)
  end

  it 'copies assigned roots and redacts custom adapter exceptions' do
    root = 'root'.b
    agent.root_key = root
    root.replace('other')
    expect(agent.root_key).to eq('root'.b)
    expect(agent.root_key).to be_frozen
    allow(client).to receive(:query) { raise 'private' }
    expect { agent.query_signed(signed.to_bytes, **expected) }.to raise_error(IcAgent::TransportError) { |e|
      expect(e.message).not_to include('private')
      expect(e.request_id).to eq(signed.request_id)
    }
  end

  it 'pins the receiver before inspecting the envelope' do
    wire = signed.to_bytes
    replacement = instance_double(IcAgent::Client)
    allow(IcAgent::Signing).to receive(:verify).and_wrap_original do |verify, *args|
      agent.client = replacement
      verify.call(*args)
    end
    expect(replacement).not_to receive(:query)
    expect(client).to receive(:query).once.and_raise(IcAgent::TransportError, 'offline')
    expect { agent.query_signed(wire, **expected) }.to raise_error(IcAgent::TransportError)
  end

  it 'bounds a blocking adapter even if the wall clock stops advancing' do
    query = signed
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :nanosecond)
                                             .and_return(query.ingress_expiry - 100_000_000)
    expect(client).to receive(:query).once do
      sleep 0.5
      raise 'Blocking adapter outlived the query'
    end
    expect { agent.query_signed(query.to_bytes, **expected) }.to raise_error(IcAgent::TimeoutError) do |error|
      expect(error.request_id).to eq(query.request_id)
    end
  end
end
