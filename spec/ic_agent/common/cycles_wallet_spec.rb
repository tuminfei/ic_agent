require 'spec_helper'

describe IcAgent::Common::CyclesWallet do
  it 'queries the selected wallet by id' do
    agent = instance_double(IcAgent::Agent)
    allow(IcAgent::Agent).to receive(:new).and_return(agent)
    id = 'aanaa-xaaaa-aaaah-aaeiq-cai'
    expect(agent).to receive(:query_raw).with(id, 'name', '4449444c0000', kind_of(Array), id)
      .and_return([{ 'value' => 'Cycles' }])
    expect(described_class.new(nil, id).canister.name).to eq(['Cycles'])
  end
end
