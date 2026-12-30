# frozen_string_literal: true

require 'spec_helper'
require_relative '../../test/experimental/chain'

RSpec.describe ChainReplay do
  # Python hashlib.sha256, H(H(b'n') + H(b'\x01')), then H(H(b'phash') + H(first)).
  let(:first) { ['a4c2d11b2bf3c3ec2bd1b069b55b00edf02619afbe524cb50df21c046359ec0c'].pack('H*') }
  let(:last) { ['ffbd6f8f1574240022211608fb9e17c080296dd73028500e820bb654b259f16d'].pack('H*') }
  let(:tree) { [1, [2, 'last_block_hash'.b, [3, last]], [2, 'last_block_index'.b, [3, "\x01".b]]] }
  let(:agent) { double('reader', root_key: key) }
  let(:chain) { described_class.new(agent, '2vxsx-fae', IcAgent::Certification.new(agent.root_key)) }
  let(:blocks) do
    [{ 'id' => 0, 'block' => { 'Map' => [['n', { 'Nat' => 1 }]] } },
     { 'id' => 1, 'block' => { 'Map' => [['phash', { 'Blob' => first.bytes }]] } }]
  end

  let(:now) { 1_800_000_000_000_000_000 }
  let(:secret) { 12345 }
  let(:key) { public_der(secret) }

  def public_der(sk)
    [IcAgent::BLS_DER_PREFIX + BLS.get_public_key(sk, key_type: :g2).to_hex(compressed: true)].pack('H*')
  end

  def certificate_tree(value)
    return [3, value.b] if value.is_a?(String)

    value.sort.map { |label, item| [2, label.b, certificate_tree(item)] }.reduce { |a, b| [1, a, b] }
  end

  def signed(sk, fields = {}, delegation = nil, time: now)
    t = certificate_tree(fields.merge('time' => LEB128.encode_unsigned(time).string))
    msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(t).unpack1('H*')
    signature = [BLS.sign(msg, sk, sig_type: :g1).to_hex(compressed: true)].pack('H*')
    IcAgent::CBOR::Tagged.new(55_799, { 'tree' => t, 'signature' => signature, 'delegation' => delegation }.compact)
  end

  it 'honors explicit verifier rejection on the ledger tip before fetching any blocks' do
    native = IcAgent::NativeBLS.allocate
    expect(native).to receive(:verify).once.and_return(false)
    reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, nil, nil, 240, key, native_bls: native)
    root = IcAgent::Certificate.reconstruct(tree)
    cert = signed(secret, { 'canister' => { "\x04".b => { 'certified_data' => root } } })
    type = IcAgent::Interface.new('ICRC-3').signature('icrc3_get_tip_certificate').last.first
    value = [{ 'certificate' => IcAgent::CBOR.encode(cert).bytes, 'hash_tree' => IcAgent::CBOR.encode(tree).bytes }]
    bytes = IcAgent::Candid.encode_bytes([{ type: type, value: value }])
    reader.define_singleton_method(:query_bytes) do |_, method, *|
      raise 'Unexpected block read' unless method == 'icrc3_get_tip_certificate'

      bytes
    end
    expect { IcAgent::Standards::Ledger.new(reader, '2vxsx-fae').certified_blocks(count: 1) }
      .to raise_error(IcAgent::VerificationError, /Invalid state signature/)
  end

  it 'checks a signed synthetic tip across two archives and rejects inconsistent evidence' do
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :nanosecond).and_return(now)
    data = { 'canister' => { IcAgent::Principal.from_str('2vxsx-fae').bytes => { 'certified_data' => IcAgent::Certificate.reconstruct(tree) } } }
    cert = signed(secret, data)
    archives = %w[ryjl3-tyaaa-aaaaa-aaaba-cai qhbym-qaaaa-aaaaa-aaafq-cai]
    routes = archives.each_with_index.map { |id,i| { 'args' => [{'start'=>i,'length'=>1}], 'callback'=>[id,'history'] } }.reverse
    allow(agent).to receive(:query_raw) do |id,name,*|
      value = case name
              when 'icrc3_get_tip_certificate' then [{'certificate'=>IcAgent::CBOR.encode(cert).bytes,'hash_tree'=>IcAgent::CBOR.encode(tree).bytes}]
              when 'icrc3_get_blocks' then {'log_length'=>2,'blocks'=>[],'archived_blocks'=>routes}
              when 'history' then {'blocks'=>[JSON.parse(JSON.generate(blocks.fetch(archives.index(id))))],'archived_blocks'=>[]}
              else raise name
              end
      [{'value'=>value}]
    end
    expect(chain.replay(count: 2, requests: 4).map(&:first)).to eq([0,1])
    expect { chain.replay(count: 2, requests: 3) }.to raise_error(IcAgent::ProtocolError)
    blocks[0]['block']['Map'][0][1]['Nat']=2
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::VerificationError,/mismatch/)
    blocks[0]['block']['Map'][0][1]['Nat']=1
    routes << routes.first
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::ProtocolError)
    routes.pop
    [signed(secret+1,data),signed(secret,data,time: now-301*10**9)].each do |invalid|
      cert=invalid
      expect { chain.replay(count: 2) }.to raise_error(IcAgent::VerificationError)
    end
  end
end

RSpec.describe IcAgent::Standards::Ledger do
  it 'applies the aggregate reply limit before Candid decoding' do
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, nil)
    agent.define_singleton_method(:query_bytes) { |*| 'bad'.b }
    ledger = described_class.new(agent, '2vxsx-fae')
    expect { ledger.certified_blocks(count: 1, bytes: 2) }.to raise_error(IcAgent::VerificationError, /budget/)
  end
end

RSpec.describe 'Archive identity isolation' do
  it 'requires query verification, anonymizes callbacks and maps decoding errors' do
    identity = IcAgent::Identity.new
    id = '2vxsx-fae'
    insecure = IcAgent::Agent.new(identity, nil, verify_query_signatures: false)
    expect { IcAgent::Standards::Ledger.new(insecure, id).certified_blocks(count: 2) }
      .to raise_error(IcAgent::VerificationError, /required/)
    agent = IcAgent::Agent.new(identity, nil)
    senders = []
    agent.define_singleton_method(:query_bytes) do |*|
      senders << get_principal.to_str
      'DIDL'.b
    end
    expect { IcAgent::Standards::Ledger.new(agent, id).certified_blocks(count: 2) }
      .to raise_error(IcAgent::DecodeError)
    expect(senders).to eq(['2vxsx-fae'])
    expect(agent.identity).to equal(identity)
  end
end
