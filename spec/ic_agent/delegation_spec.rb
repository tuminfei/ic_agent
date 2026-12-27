# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::DelegateIdentity do
  let(:root) { IcAgent::Identity.new('', 'secp256k1') }
  let(:leaf) { IcAgent::Identity.new }
  let(:target) { IcAgent::Principal.anonymous.bytes }
  let(:data) { { 'pubkey' => leaf.der_pubkey, 'expiration' => 127, 'targets' => [target], 'permissions' => 'queries' } }
  let(:signature) { root.sign("\x1Aic-request-auth-delegation".b + IcAgent::Utils.to_request_id(data)).last }
  let(:chain) do
    { 'publicKey' => root.der_pubkey, 'delegations' => [{ 'delegation' => data, 'signature' => signature }] }
  end
  let(:delegated) { described_class.new(leaf, chain, clock: -> { 126 }) }

  it 'signs a read_state envelope with the delegated root and effective route' do
    request = { 'sender' => delegated.sender.bytes, 'request_type' => 'read_state' }
    id, bytes = IcAgent::Request.sign_request(request, delegated, effective_id: '2vxsx-fae')
    envelope = IcAgent::CBOR.decode(bytes)
    expect(envelope.fetch('sender_pubkey')).to eq(root.der_pubkey)
    expect(envelope.fetch('sender_delegation').size).to eq(1)
    expect(leaf.verify(IcAgent::IC_REQUEST_DOMAIN_SEPARATOR + id, envelope.fetch('sender_sig'))).to be(true)
  end

  it 'checks key binding, target and permissions before signing' do
    expect(delegated.sender.to_s).to eq(root.sender.to_s)
    expect(leaf.verify('m', delegated.sign('m', target: target, request_type: 'query').last)).to be(true)
    expect { delegated.sign('m', target: target, request_type: 'call') }.to raise_error(IcAgent::VerificationError)
    expect { delegated.sign('m', target: ''.b, request_type: 'query') }.to raise_error(IcAgent::VerificationError)
    expect { described_class.new(root, chain) }.to raise_error(IcAgent::VerificationError)
  end

  it 'checks expiry on each use and does not retain mutable input' do
    now = 126
    id = described_class.new(leaf, chain, clock: -> { now })
    data['targets'].clear
    expect(id.sign('m', target: target, request_type: 'read_state').last.bytesize).to eq(64)
    now = 127
    expect { id.sign('m', target: target, request_type: 'query') }.to raise_error(IcAgent::VerificationError)
  end

  it 'rejects modified delegations and keeps private fields out of diagnostics' do
    expect(delegated.inspect).to eq('#<IcAgent::DelegateIdentity>')
    chain['delegations'].first['delegation']['expiration'] += 1
    expect { described_class.new(leaf, chain) }.to raise_error(IcAgent::VerificationError)
    expect { described_class.from_json('private-fixture', '{}') }.to raise_error(IcAgent::VerificationError) do |e|
      expect(e.full_message).not_to include('private-fixture')
    end
  end

  it 'omits authentication fields for anonymous requests' do
    id = IcAgent::Identity.anonymous
    _, envelope = IcAgent::Request.sign_request({ 'sender' => id.sender.bytes }, id)
    expect(IcAgent::CBOR.decode(envelope).keys).to eq(['content'])
  end

  it 'checks external signer output and redacts callback errors' do
    id = IcAgent::ExternalIdentity.new(leaf.der_pubkey) { |bytes| leaf.sign(bytes).last }
    expect(id.sign('a')).to eq(leaf.sign('a'))
    broken = IcAgent::ExternalIdentity.new(leaf.der_pubkey) { raise 'private-fixture' }
    expect { broken.sign('a') }.to raise_error(IcAgent::VerificationError) do |e|
      expect(e.full_message).not_to include('private-fixture')
    end
  end

  %w[ed25519 secp256k1].each do |curve|
    it "round trips #{curve} PKCS#8 and verifies compact signatures" do
      identity = IcAgent::Identity.new('', curve)
      copy = IcAgent::Identity.from_pem(identity.to_pem)
      expect(copy.sender.to_s).to eq(identity.sender.to_s)
      expect(copy.inspect).to eq("#<IcAgent::Identity #{curve}>")
      signature = identity.sign('fixture').last
      expect(copy.verify('fixture', signature)).to be(true)
      expect(copy.verify('other', signature)).to be(false)
    end
  end
end
