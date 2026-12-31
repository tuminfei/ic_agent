# frozen_string_literal: true

require 'spec_helper'
require_relative '../../test/experimental/chain'

RSpec.describe ChainReplay do
  # Python hashlib.sha256, H(H(b'n') + H(b'\x01')), then H(H(b'phash') + H(first)).
  let(:first) { ['a4c2d11b2bf3c3ec2bd1b069b55b00edf02619afbe524cb50df21c046359ec0c'].pack('H*') }
  let(:last) { ['ffbd6f8f1574240022211608fb9e17c080296dd73028500e820bb654b259f16d'].pack('H*') }
  let(:tree) { [1, [2, 'last_block_hash'.b, [3, last]], [2, 'last_block_index'.b, [3, "\x01".b]]] }
  let(:agent) { double('reader', root_key: IcAgent::IC_ROOT_KEY) }
  let(:chain) { described_class.new(agent, '2vxsx-fae', IcAgent::Certification.new(agent.root_key)) }
  let(:blocks) do
    [{ 'id' => 0, 'block' => { 'Map' => [['n', { 'Nat' => 1 }]] } },
     { 'id' => 1, 'block' => { 'Map' => [['phash', { 'Blob' => first.bytes }]] } }]
  end

  before do
    allow(agent).to receive(:query_raw) do |_id, name, *|
      result = case name
               when 'icrc3_get_tip_certificate'
                 [{ 'certificate' => [160], 'hash_tree' => IcAgent::CBOR.encode(tree).bytes }]
               when 'icrc3_get_blocks'
                 { 'log_length' => 2, 'blocks' => JSON.parse(JSON.generate(blocks)), 'archived_blocks' => [] }
               else raise name
               end
      [{ 'value' => result }]
    end
  end

  it 'refuses a malformed certificate before accepting a matching chain' do
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::VerificationError)
  end

  it 'verifies both blocks after a simulated trust check and fails closed' do
    verifier = instance_double(IcAgent::Certification, certified_data!: true)
    allow(IcAgent::Certification).to receive(:new).with(agent.root_key).and_return(verifier)
    expect(verifier).to receive(:certified_data!).with(IcAgent::CBOR::Tagged.new(55_799, {}),
                                                      '2vxsx-fae', IcAgent::Certificate.reconstruct(tree)).at_least(:once)
    expect(chain.replay(count: 2).map(&:first)).to eq([0, 1])
    expect { chain.replay(count: 2, bytes: 1) }.to raise_error(IcAgent::VerificationError)
    blocks.first['block']['Map'].clear
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::VerificationError, /mismatch/)
    blocks.last['id'] = 0
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::ProtocolError)
    tree[1] = [4, last]
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::VerificationError, /witness/)
  end

  it 'accounts for arbitrary precision Candid values and rejects ambiguous witnesses' do
    big = { 'Array' => [{ 'Nat' => 20 * 10**18 }, { 'Int' => -(2**90) }] }
    expect(chain.send(:value_bytes, big)).to eq(2 + 1 + 10 + 1 + 13)
    [[1, tree[2], tree[1]], [1, tree[1], [1, tree[2], tree[2]]]].each do |bad|
      tree.replace(bad)
      expect { chain.replay(count: 2) }.to raise_error(IcAgent::VerificationError, /tree|labels/)
    end
  end

  it 'replays verified temporary rows and rejects tampering before delivery' do
    require 'tempfile'
    allow(chain.instance_variable_get(:@verifier)).to receive(:certified_data!).and_return(true)
    Tempfile.create(anonymous: true, binmode: true) do |file|
      seen = []
      chain.replay(count: 2, spool: file) { |i, row, digest| seen << [i, row.frozen?, digest] }
      expect(seen).to eq([[0, true, first], [1, true, last]])
      file.rewind
      file.write('x')
      expect { chain.send(:read_block, file, [0, 0, 1, Digest::SHA256.digest('a')]) }.to raise_error(IcAgent::VerificationError)
      blocks.first['block']['Map'].clear
      expect { chain.replay(count: 2, spool: file) { raise 'exposed' } }.to raise_error(IcAgent::VerificationError)
    end
  end
end
