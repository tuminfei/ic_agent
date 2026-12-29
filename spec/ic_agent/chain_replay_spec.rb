# frozen_string_literal: true

require 'spec_helper'
require_relative '../../test/experimental/chain'

RSpec.describe ChainReplay do
  # Python hashlib.sha256, H(H(b'n') + H(b'\x01')), then H(H(b'phash') + H(first)).
  let(:first) { ['a4c2d11b2bf3c3ec2bd1b069b55b00edf02619afbe524cb50df21c046359ec0c'].pack('H*') }
  let(:last) { ['ffbd6f8f1574240022211608fb9e17c080296dd73028500e820bb654b259f16d'].pack('H*') }
  let(:tree) { [1, [2, 'last_block_hash'.b, [3, last]], [2, 'last_block_index'.b, [3, "\x01".b]]] }
  let(:agent) { double('reader', root_key: IcAgent::IC_ROOT_KEY) }
  let(:chain) { described_class.new(agent, '2vxsx-fae') }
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
                 { 'log_length' => 2, 'blocks' => blocks, 'archived_blocks' => [] }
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
    expect(chain.replay(count: 2).map(&:first)).to eq([0, 1])
    expect { chain.replay(count: 2, bytes: 1) }.to raise_error(IcAgent::VerificationError)
    blocks.first['block']['Map'].clear
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::VerificationError, /mismatch/)
    blocks.last['id'] = 0
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::ProtocolError)
    tree[1] = [4, last]
    expect { chain.replay(count: 2) }.to raise_error(IcAgent::VerificationError, /witness/)
  end
end
