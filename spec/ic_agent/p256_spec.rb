# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'P-256 identities' do
  let(:identity) { IcAgent::Identity.new('', 'p256') }

  it 'imports PKCS#8, SEC1 and encrypted PEM and uses compact signatures' do
    key = OpenSSL::PKey::EC.generate('prime256v1')
    [key.private_to_pem, key.to_pem, key.private_to_pem('aes-256-cbc', 'temporary')].each do |pem|
      id = IcAgent::Identity.from_pem(pem, password: 'temporary')
      expect(id.der_pubkey).to eq(key.public_to_der)
      expect(id.sender.bytes).to eq(OpenSSL::Digest::SHA224.digest(key.public_to_der) + "\x02".b)
      expect(IcAgent::Principal.self_authenticating(key.public_to_der.unpack1('H*')).bytes).to eq(id.sender.bytes)
      expect(id.key_type).to eq('p256')
      expect(id.inspect).not_to include(id.privkey)
      expect(IcAgent::Identity.from_pem(id.to_pem).sender.to_str).to eq(id.sender.to_str)
      sig = id.sign('hello').last
      expect(sig.bytesize).to eq(64)
      expect(id.verify('hello', sig)).to be(true)
      expect(id.verify('other', sig)).to be(false)
      expect(identity.verify('hello', sig)).to be(false)
    end
  end

  it 'rejects invalid keys, curves and malformed signer results' do
    expect { IcAgent::Identity.new('00' * 32, 'p256') }.to raise_error(ArgumentError)
    other = OpenSSL::PKey::EC.generate('secp384r1')
    expect { IcAgent::Identity.from_pem(other.private_to_pem) }.to raise_error(ArgumentError)
    expect { IcAgent::Identity.from_pem(identity.vk.public_to_pem) }.to raise_error(ArgumentError)
    expect(identity.verify('hello', "\0".b * 64)).to be(false)
    external = IcAgent::ExternalIdentity.new(identity.der_pubkey) { |msg| identity.sign(msg).last }
    expect(external.sign('hello').first).to eq(identity.der_pubkey)
    wrong = IcAgent::ExternalIdentity.new(identity.der_pubkey) { identity.sign('other').last }
    expect { wrong.sign('hello') }.to raise_error(IcAgent::VerificationError)
  end

  it 'verifies delegated signatures and preserves query-only restrictions and expiry' do
    session = IcAgent::Identity.new('', 'p256')
    link = { 'pubkey' => session.der_pubkey, 'expiration' => 100, 'permissions' => 'queries', 'targets' => [''.b] }
    signature = identity.sign("\x1Aic-request-auth-delegation".b + IcAgent::Utils.to_request_id(link)).last
    chain = { 'publicKey' => identity.der_pubkey, 'delegations' => [{ 'delegation' => link, 'signature' => signature }] }
    now = 99
    delegated = IcAgent::DelegateIdentity.new(session, chain, clock: -> { now })
    expect(delegated.remaining_ns).to eq(1)
    expect(session.verify('msg', delegated.sign('msg', target: ''.b, request_type: 'query').last)).to be(true)
    expect { delegated.sign('msg', target: ''.b, request_type: 'call') }.to raise_error(IcAgent::VerificationError)
    expect { delegated.sign('msg', target: 'x'.b, request_type: 'query') }.to raise_error(IcAgent::VerificationError)
    now = 100
    expect(delegated.remaining_ns).to eq(0)
    expect { delegated.sign('msg', target: ''.b, request_type: 'query') }.to raise_error(IcAgent::VerificationError)
  end
end
