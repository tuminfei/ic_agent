# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Standards::Management do
  let(:id) { '2vxsx-fae' }
  let(:agent) { instance_double(IcAgent::Agent) }
  subject(:management) { described_class.new(agent) }

  def logs(*indexes)
    [{ 'value' => { 'canister_log_records' => indexes.map { |i| { 'idx' => i } } } }]
  end

  it 'routes queries to the target and propagates denial without an update' do
    expect(agent).to receive(:query_raw).with('aaaaa-aa', 'canister_metrics', anything, anything, id)
                                        .and_return([{ 'value' => { 'cycles_consumed' => 2**80 } }])
    expect(management.canister_metrics(id)['cycles_consumed']).to eq(2**80)
    expect(agent).to receive(:query_raw).with('aaaaa-aa', 'fetch_canister_logs', anything, anything, id)
                                        .and_raise(IcAgent::ProtocolError, 'denied')
    expect { management.fetch_canister_logs(id) }.to raise_error(IcAgent::ProtocolError, 'denied')
  end

  it 'encodes time ranges and resumes filtered pages by log index' do
    pages = [logs(9), logs(1, 2), logs(2, 3), logs]
    requests = []
    allow(agent).to receive(:query_raw) do |_, name, hex, _, route|
      expect(route).to eq(id)
      types = IcAgent::Interface.new('ic').signature(name)[1]
      requests << IcAgent::Candid.decode(hex, types).first.fetch('value').fetch('filter').first
      pages.shift
    end
    expect(management.fetch_canister_logs(id, by_timestamp_nanos: 8...10).first['idx']).to eq(9)
    expect(management.each_canister_log(id, by_idx: 1...6).map { |r| r['idx'] }).to eq([1, 2, 3])
    expect(requests.shift).to eq('by_timestamp_nanos' => { 'start' => 8, 'end' => 10 })
    expect(requests.map { |r| r['by_idx']['start'] }).to eq([1, 3, 4])
  end

  it 'rejects disorder before yielding any part of a page and defaults the optional filter' do
    allow(agent).to receive(:query_raw).and_return(logs, logs(2, 1, 3))
    expect(management.call(:fetch_canister_logs, { 'canister_id' => id })).to eq('canister_log_records' => [])
    delivered = []
    expect { management.each_canister_log(id, by_idx: 1...4) { |row| delivered << row } }.to raise_error(IcAgent::ProtocolError)
    expect(delivered).to be_empty
  end

  it 'bounds paging and rejects invalid ranges and stalled responses' do
    [1..2, -1...3, 0...2**64, 4...4, false].each do |range|
      expect { management.fetch_canister_logs(id, by_idx: range) }.to raise_error(ArgumentError)
    end
    expect { management.fetch_canister_logs(id, by_idx: 1...2, by_timestamp_nanos: 2...3) }.to raise_error(ArgumentError)
    allow(agent).to receive(:query_raw).and_return(logs(1))
    expect { management.each_canister_log(id, by_idx: 1...3, max_requests: 1).to_a }.to raise_error(IcAgent::ProtocolError, /limit/)
    expect { management.each_canister_log(id, by_idx: 1...3).to_a }.to raise_error(IcAgent::ProtocolError, /progress/)
  end

  it 'round trips deployment history with and without an argument hash' do
    types = IcAgent::Interface.new('ic').signature('canister_info')[2]
    [[], [[0] * 32]].each do |hash|
      deployment = { 'mode' => { 'install' => nil }, 'module_hash' => [1] * 32, 'args_hash' => hash }
      change = { 'canister_version' => 10, 'timestamp_nanos' => 12, 'details' => [{ 'code_deployment' => deployment }],
                 'origin' => { 'from_user' => { 'user_id' => id } } }
      info = { 'controllers' => [id], 'module_hash' => [], 'recent_changes' => [change], 'total_num_changes' => 1 }
      wire = IcAgent::Candid.encode([{ type: types.first, value: info }])
      expect(agent).to receive(:query_raw).with('aaaaa-aa', 'canister_info', anything, anything, id)
                                          .and_return(IcAgent::Candid.decode(wire, types))
      result = management.call(:canister_info, { 'canister_id' => id, 'num_requested_changes' => [1] })
      expect(result.dig('recent_changes', 0, 'details', 0, 'code_deployment', 'args_hash')).to eq(hash)
    end
    settings = IcAgent::Interface.new('ic').signature('canister_status')[2].first.fields.fetch('settings')
    expect(settings.fields.keys).to include('status_visibility', 'log_memory_limit')
  end

  it 'checks canonical nanoseconds and distinguishes absent and unknown proofs' do
    state = IcAgent::SystemState
    field = 'canister_creation_timestamp'
    wrap = ->(node) { IcAgent::CBOR::Tagged.new(55_799, { 'tree' => node }) }
    leaf = ->(bytes) { wrap.call([2, 'canister'.b, [2, "\x04".b, [2, field.b, [3, bytes.b]]]]) }
    expect(agent).to receive(:read_state_raw).with(id, [['canister', "\x04".b, field]]).exactly(4).times
      .and_return(leaf.call(LEB128.encode_unsigned(2**63).string), leaf.call("\x80"), leaf.call("\x80\0"), wrap.call([4, 'x'.b * 32]))
    expect(state.canister_creation_timestamp(agent, id)).to eq(2**63)
    2.times { expect { state.canister_creation_timestamp(agent, id) }.to raise_error(IcAgent::DecodeError) }
    expect { state.canister_creation_timestamp(agent, id) }.to raise_error(IcAgent::VerificationError)
    expect(agent).to receive(:read_state_raw).with(id, [['canister', "\x04".b, 'last_install_timestamp']]).and_return(wrap.call([0]))
    expect(state.last_install_timestamp(agent, id)).to be_nil
  end
end
