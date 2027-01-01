# frozen_string_literal: true

RSpec.describe 'ICRC discovery' do
  let(:agent) { double }
  let(:id) { '2vxsx-fae' }
  let(:entry) { { 'name' => 'ICRC-10', 'url' => 'https://example.org/reference' } }

  it 'reads a standard without following its URL' do
    expect(agent).to receive(:query_raw).with(id, 'icrc10_supported_standards', '4449444c0000', anything, id)
                                        .and_return([{ 'value' => [entry] }])
    expect(IcAgent::Standards.discover(agent, id)).to eq([entry])
  end

  [nil, [1], [{}], Array.new(257), [{ 'name' => '', 'url' => 'a' }],
   [{ 'name' => 'n', 'url' => 'x' * 2049 }]].each_with_index do |bad, index|
    it "refuses malformed discovery #{index}" do
      allow(agent).to receive(:query_raw).and_return([{ 'value' => bad }])
      expect { IcAgent::Standards.discover(agent, id) }.to raise_error(IcAgent::ProtocolError)
    end
  end

  it 'distinguishes permission requests from queries and approvals' do
    call = IcAgent::SignerCall.new(canister_id: id, sender: 'ryjl3-tyaaa-aaaaa-aaaba-cai',
                                   method: 'go', arg: IcAgent::Candid.encode_bytes([]))
    request = call.request_permissions
    expect(request.fetch('method')).to eq('icrc25_request_permissions')
    expect(request.dig('params', 'scopes')).to eq([{ 'method' => 'icrc49_call_canister' }])
    approval = call.approve { true }
    expect { approval.request(request.merge('result' => { 'scopes' => [] })) }.to raise_error(IcAgent::VerificationError)
    expect { approval.request(call.permissions) }.to raise_error(IcAgent::VerificationError)
  end
end
