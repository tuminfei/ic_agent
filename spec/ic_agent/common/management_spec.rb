require 'spec_helper'

describe IcAgent::Common::Management do
  it 'dispatches canister_info as an update without a network client call' do
    agent = instance_double(IcAgent::Agent)
    allow(IcAgent::Agent).to receive(:new).and_return(agent)
    query = { 'canister_id' => 'zri47-daaaa-aaaah-adjzq-cai', 'num_requested_changes' => [0] }
    expect(agent).to receive(:update_raw).with('aaaaa-aa', 'canister_info',
      kind_of(String), kind_of(Array), anything).and_return([{ 'value' => { 'total_num_changes' => 0 } }])
    expect(described_class.new.canister.canister_info(query)).to eq([{ 'total_num_changes' => 0 }])
  end
end
