require 'spec_helper'

describe IcAgent::Common::Ledger do
  let(:agent) { instance_double(IcAgent::Agent) }
  let(:ledger) { described_class.new.canister }

  before { allow(IcAgent::Agent).to receive(:new).and_return(agent) }

  {
    'name' => { '_1224700491_' => 'Internet Computer' },
    'symbol' => { '_4007505752_' => 'ICP' },
    'transfer_fee' => { 'transfer_fee' => { '_5035232_' => 10_000 } }
  }.each do |method, value|
    it "dispatches #{method} to the ledger" do
      id = described_class::CANISTER_ID
      expect(agent).to receive(:query_raw).with(id, method, kind_of(String), kind_of(Array), id)
        .and_return([{ 'value' => value }])
      args = method == 'transfer_fee' ? [{}] : []
      expect(ledger.public_send(method, *args)).to eq([value])
    end
  end
end
