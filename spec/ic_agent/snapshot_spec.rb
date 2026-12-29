# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Standards::Management do
  let(:id) { '2vxsx-fae' }
  let(:agent) { instance_double(IcAgent::Agent) }
  let(:service) { described_class.new(agent) }

  it 'only replaces or restores an explicitly identified snapshot' do
    expected = {
      'take_canister_snapshot' => { 'replace_snapshot' => [], 'uninstall_code' => [] },
      'list_canister_snapshots' => {},
      'load_canister_snapshot' => { 'snapshot_id' => [0, 255] },
      'delete_canister_snapshot' => { 'snapshot_id' => [0, 255] }
    }
    expect(agent).to receive(:submit_update).exactly(4).times do |target, method, payload, _, route|
      expect([target, route]).to eq(['aaaaa-aa', id])
      fields = IcAgent::Candid.decode(payload, IcAgent::Interface.new('ic').signature(method)[1]).first['value']
      expect(fields).to include(expected.fetch(method).merge('canister_id' => id))
    end
    service.take_canister_snapshot(id)
    service.list_canister_snapshots(id)
    service.load_canister_snapshot(id, [0, 255])
    service.delete_canister_snapshot(id, [0, 255].pack('C*'))
    expect { service.load_canister_snapshot(id, []) }.to raise_error(ArgumentError)
    expect { service.take_canister_snapshot(id, replace: [256]) }.to raise_error(ArgumentError)
  end

  it 'propagates permission failures and lost replies without retrying' do
    request = 'q'.b * 32
    expect(agent).to receive(:submit_update).twice.and_raise(IcAgent::UnknownOutcomeError.new('lost', request_id: request))
    expect { service.load_canister_snapshot(id, [1]) }.to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id).to eq(request) }
    expect { service.delete_canister_snapshot(id, [1]) }.to raise_error(IcAgent::UnknownOutcomeError)
    expect(agent).to receive(:submit_update).once.and_raise(IcAgent::RejectError.new(request_id: request, reject_code: 4))
    expect { service.take_canister_snapshot(id) }.to raise_error(IcAgent::RejectError)
  end
end
