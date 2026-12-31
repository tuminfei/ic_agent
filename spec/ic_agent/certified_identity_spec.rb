# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/certified_sender'

RSpec.describe IcAgent::CertifiedIdentity do
  let(:root) { CertifiedSender.root }
  let(:vector) { CertifiedSender.vector }
  let(:identity) { described_class.new(*vector.take(2), sender_info: vector.last, root_key: root) }
  let(:agent) { IcAgent::Agent.new(identity, nil, nil, 240, root) }

  %i[sign_query sign_update].each do |operation|
    it "authenticates the attributes in #{operation}" do
      signed = agent.public_send(operation, 'rrkah-fqaaa-aaaaa-aaaaq-cai', 'read', 'arg'.b)
      expect(IcAgent::CBOR.decode(signed.to_bytes).fetch('content')['sender_info']).to eq(vector.last)
      expect(signed.request_id.bytesize).to eq(32)
      expect(identity.inspect).not_to include('test')
    end
  end

  it 'omits attributes from read_state and checks the original trust root' do
    signed = agent.sign_request_status('rrkah-fqaaa-aaaaa-aaaaq-cai', 'a'.b * 32)
    content = IcAgent::CBOR.decode(signed.to_bytes).fetch('content')
    expect(content.keys.sort).to eq(%w[ingress_expiry paths request_type sender])
    expect(signed.request_id).to eq(IcAgent::Utils.to_request_id(content))
    expect do
      IcAgent::Request.sign_request(content.merge('sender_info' => vector.last), identity, root_key: root)
    end.to raise_error(ArgumentError, /sender_info/)
    expect do
      IcAgent::Request.sign_request(content, identity, effective_id: signed.canister_id)
    end.to raise_error(IcAgent::VerificationError)
    expect do
      IcAgent::SignedStatus.new(signed.to_bytes, canister_id: signed.canister_id,
                                sender: signed.sender, request_id: signed.update_id)
    end.to raise_error(IcAgent::VerificationError)
  end

  it 'rejects an expired session even with fresh certificates' do
    args = CertifiedSender.vector(lifetime: -1)
    expect { described_class.new(*args.take(2), sender_info: args.last, root_key: root) }
      .to raise_error(IcAgent::VerificationError)
  end

  it 'checks the older delegation proof when reading attributes and signing' do
    now = Time.now.to_i * 10**9
    session, chain, = CertifiedSender.vector(now - 240 * 10**9)
    attrs = CertifiedSender.vector(now).last
    id = described_class.new(session, chain, sender_info: attrs, root_key: root)
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :nanosecond).and_return(now + 80 * 10**9)
    expect { id.sender_info(root) }.to raise_error(IcAgent::VerificationError)
    expect { id.sign('msg'.b, request_type: 'read_state') }.to raise_error(IcAgent::VerificationError)
  end

  it 'checks the status delegation' do
    expect(agent.sign_request_status('rrkah-fqaaa-aaaaa-aaaaq-cai', 'a'.b * 32).update_id).to eq('a' * 32)
  end

  %w[info signer sig].each do |field|
    it "rejects changed #{field}" do
      vector.last[field] = 'invalid'.b
      expect { identity }.to raise_error(IcAgent::VerificationError)
    end
  end

  it 'rejects a mismatched agent root before signing' do
    expect { identity.sender_info(IcAgent::IC_ROOT_KEY) }.to raise_error(IcAgent::VerificationError)
  end

  it 'rejects old proofs even for unexpired sessions' do
    args = CertifiedSender.vector((Time.now.to_i - 400) * 10**9)
    expect { described_class.new(*args.take(2), sender_info: args.last, root_key: root) }.to raise_error(IcAgent::VerificationError)
  end
  # Reissue the sender proof under a separate synthetic subnet key.
  def delegated_info(kind, age: 0)
    info = vector.last
    proof = IcAgent::Certification.decode(info.fetch('sig')).value
    leaf = IcAgent::Certification.decode(proof.fetch('certificate')).value
    key = [IcAgent::BLS_DER_PREFIX + BLS.get_public_key(54321, key_type: :g2).to_hex(compressed: true)].pack('H*')
    subnet = 'subnet'.b
    ranges = IcAgent::CBOR.encode([[info['signer'], info['signer']]])
    fields = [1, [2, 'canister_ranges'.b, [3, ranges]], [2, 'public_key'.b, [3, key]]]
    fields = [1, fields, [2, 'type'.b, [3, kind.b]]] if kind
    time = LEB128.encode_unsigned((Time.now.to_i - age) * 10**9).string.b
    tree = [1, [2, 'subnet'.b, [2, subnet, fields]], [2, 'time'.b, [3, time]]]
    sign = lambda do |node, secret|
      msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(node).unpack1('H*')
      [BLS.sign(msg, secret, sig_type: :g1).to_hex(compressed: true)].pack('H*')
    end
    parent = CertifiedSender.tagged('tree' => tree, 'signature' => sign.call(tree, 12345))
    link = { 'subnet_id' => subnet, 'certificate' => parent }
    child = leaf.merge('delegation' => link, 'signature' => sign.call(leaf.fetch('tree'), 54321))
    info.merge('sig' => CertifiedSender.tagged(proof.merge('certificate' => CertifiedSender.tagged(child))))
  end

  it 'enforces a shorter parent age on signing and relay without changing the shared identity' do
    attrs = delegated_info('application', age: 3600)
    signer = described_class.new(*vector.take(2), sender_info: attrs, root_key: root)
    target = 'rrkah-fqaaa-aaaaa-aaaaq-cai'
    strict = IcAgent::Agent.new(signer, nil, nil, 240, root, config: IcAgent::AgentConfig.new(delegation_age: 60))
    normal = IcAgent::Agent.new(signer, nil, nil, 240, root)
    %i[sign_query sign_update].each do |action|
      expect { strict.public_send(action, target, 'test', 'arg'.b) }.to raise_error(IcAgent::VerificationError)
      signed = normal.public_send(action, target, 'test', 'arg'.b)
      inspect_method = action == :sign_query ? :inspect_signed_query : :inspect_signed_update
      expect do
        strict.public_send(inspect_method, signed.to_bytes, canister_id: target, method_name: 'test',
                            sender: signer.sender.to_str, request_id: signed.request_id, argument_hash: signed.argument_hash)
      end.to raise_error(IcAgent::VerificationError)
    end
  end

  it 'requires proven application subnet attributes' do
    attrs = delegated_info('application')
    trusted = described_class.new(*vector.take(2), sender_info: attrs, root_key: root)
    expect(trusted.sender_info(root)).to eq(attrs)
  end

  ['cloud_engine', 'unknown', nil].each do |kind|
    it "rejects subnet type #{kind.inspect}" do
      attrs = delegated_info(kind)
      expect { described_class.new(*vector.take(2), sender_info: attrs, root_key: root) }
        .to raise_error(IcAgent::VerificationError)
    end
  end
end
