require 'spec_helper'

# Synthetic leaves exercise the legacy path and value decoders, not BLS verification.
describe IcAgent::SyetemState do
  let(:agent) { instance_double(IcAgent::Agent) }
  let(:canister) { 'gvbup-jyaaa-aaaah-qcdwa-cai' }
  let(:subnet) { 'pjljw-kztyl-46ud4-ofrj6-nzkhm-3n4nt-wi3jt-ypmav-ijqkt-gjf66-uae' }

  def bytes(id)
    IcAgent::Principal.from_str(id).bytes
  end

  def state(path, leaf)
    tree = path.reverse.reduce([3, leaf]) { |child, label| [2, label, child] }
    cert = Struct.new(:value).new({ 'tree' => tree })
    expect(agent).to receive(:read_state_raw).with(canister, [path]).and_return(cert)
  end

  it 'decodes a fixed signed LEB128 time' do
    state(['time'], "\x2a".b)
    expect(described_class.time(agent, canister)).to eql(42)
  end

  it 'returns the subnet key bytes as hex' do
    state(['subnet', bytes(subnet), 'public_key'], "\x30\x81".b)
    expect(described_class.subnet_public_key(agent, canister, subnet)).to eql('3081')
  end

  it 'decodes tagged subnet range pairs as principals' do
    ids = %w[ywrdt-7aaaa-aaaah-qaaaa-cai e5xzy-miaaa-aaaah-7777q-cai]
    state(['subnet', bytes(subnet), 'canister_ranges'],
          "\xd9\xd9\xf7".b + IcAgent::CBOR.encode([ids.map { |id| bytes(id) }]))
    ranges = described_class.subnet_canister_ranges(agent, canister, subnet)
    expect(ranges.map { |range| range.map(&:to_s) }).to eq([ids])
  end

  it 'returns the module hash as hex' do
    state(['canister', bytes(canister), 'module_hash'], "\xab".b * 32)
    expect(described_class.canister_module_hash(agent, canister)).to eq('ab' * 32)
  end

  it 'distinguishes absent, incomplete and malformed module hashes' do
    path = ['canister', bytes(canister), 'module_hash']
    wrap = ->(tree) { IcAgent::CBOR::Tagged.new(55_799, { 'tree' => tree }) }
    expect(agent).to receive(:read_state_raw).with(canister, [path]).twice
      .and_return(wrap.call([0]), wrap.call([4, 'x'.b * 32]))
    expect(described_class.canister_module_hash(agent, canister)).to be_nil
    expect { described_class.canister_module_hash(agent, canister) }.to raise_error(IcAgent::VerificationError, /Incomplete/)
    state(path, 'x'.b * 31)
    expect { described_class.canister_module_hash(agent, canister) }.to raise_error(IcAgent::VerificationError, /Invalid module hash/)
  end

  it 'returns controllers as principals' do
    owner = 'sqgsa-5iaaa-aaaai-qbbca-cai'
    state(['canister', bytes(canister), 'controllers'], "\xd9\xd9\xf7".b + IcAgent::CBOR.encode([bytes(owner)]))
    expect(described_class.canister_controllers(agent, canister).map(&:to_s)).to eq([owner])
  end
end

RSpec.describe 'Subnet range proofs' do
  let(:agent) { instance_double(IcAgent::Agent) }

  def ranges(tree)
    id = '2vxsx-fae'
    bytes = "\x04".b
    cert = ->(t) { IcAgent::CBOR::Tagged.new(55_799, { 'tree' => t }) }
    expect(agent).to receive(:read_state_raw).with(id, [['subnet', bytes, 'canister_ranges']]).and_return(cert.call([0]))
    expect(agent).to receive(:read_state_raw) do |route, paths|
      expect(IcAgent::Route.endpoint(route, :read_state)).to eq('/api/v3/subnet/2vxsx-fae/read_state')
      expect(paths).to eq([['canister_ranges', bytes]])
      cert.call([2, 'canister_ranges'.b, [2, bytes, tree]])
    end
    IcAgent::SystemState.subnet_canister_ranges(agent, id, id)
  end

  it 'reads both shards and rejects incomplete proofs' do
    shards = %w[a c].map { |s| [2, s.b, [3, IcAgent::CBOR.encode([[s.b, s.succ.b]])]] }
    expect(ranges([1, *shards]).flatten.map(&:bytes)).to eq(%w[a b c d])
    expect { ranges([1, shards.first, [4, 'x'.b * 32]]) }.to raise_error(IcAgent::VerificationError)
  end
end
