# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Standards::Management do
  let(:agent) { instance_double(IcAgent::Agent) }
  let(:service) { described_class.new(agent) }
  let(:id) { 'rrkah-fqaaa-aaaaa-aaaaq-cai' }
  let(:rid) { 's'.b * 32 }
  let(:io) { StringIO.new(''.b) }

  it 'routes snapshot reads as updates and stops on a short segment without repeating it' do
    offsets = []
    expect(agent).to receive(:submit_update).twice do |target, name, payload, _, route|
      expect([target, name, route]).to eq(['aaaaa-aa', 'read_canister_snapshot_data', id])
      inputs = IcAgent::Interface.new('ic').signature(name)[1]
      record = IcAgent::Candid.decode(payload, inputs).first['value']
      expect(record['snapshot_id']).to eq([1])
      offsets << record.dig('kind', 'stable_memory', 'offset')
      chunk = offsets.size == 1 ? 'ab'.b : ''.b
      double(request_id: rid, wait: [{ 'value' => { 'chunk' => chunk } }])
    end
    expect do
      service.download_snapshot(id, [1], kind: :stable_memory, io: io, offset: 5, length: 3, chunk_size: 2)
    end.to raise_error(IcAgent::ProtocolError) { |e| expect(e.request_id).to eq(rid) }
    expect(offsets).to eq([5, 7])
    expect(io.string).to eq('ab')
  end

  it 'stops without fetching another segment if the destination only writes part of it' do
    receipt = double(request_id: rid, wait: [{ 'value' => { 'chunk' => 'ab'.b } }])
    expect(agent).to receive(:submit_update).once.and_return(receipt)
    expect(io).to receive(:write).once.with('ab'.b).and_return(1)
    expect { service.download_snapshot(id, [1], io: io, length: 4, chunk_size: 2) }
      .to raise_error(IOError, /Short snapshot write/)
  end

  it 'rejects invalid windows before network access' do
    expect(agent).not_to receive(:submit_update)
    [[-1, 1], [0, 0], [2**64 - 1, 2], [0, 524_289]].each do |offset, length|
      expect { service.read_canister_snapshot_data(id, [1], offset: offset, length: length) }.to raise_error(ArgumentError)
    end
    expect { service.download_snapshot(id, [1], io: io, length: 101 << 20) }.to raise_error(ArgumentError)
    expect { service.download_snapshot(id, [1], io: io, length: 1, chunk_size: 0) }.to raise_error(ArgumentError)
    expect { service.download_snapshot(id, [1], io: io, length: 1, kind: :unknown) }.to raise_error(ArgumentError)
  end
end
