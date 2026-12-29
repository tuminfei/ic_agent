# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'IC 0.72.0 protocol boundaries' do
  it 'matches test/interop/rust/src/bin/sender_info.rs without trusting attributes' do
    data = { 'method_name' => 'echo', 'ingress_expiry' => 1_700_000_000_000_000_000,
             'canister_id' => "\x01".b, 'sender' => "\x04".b, 'arg' => "DIDL\x00\x00".b,
             'sender_info' => { 'info' => "\xff\x00".b, 'signer' => "\x01".b, 'sig' => "\x00\x80".b } }
    { 'query' => 'bf18df127a9a550fab2aa6fef0b8ba3958f6913ee1ca2138853874c0b0260074',
      'call' => '8f9139109ac01977c1034c5fbeeeabe4fcf41228b060f576757f8ad707f9a4e6' }.each do |kind, expected|
      data['request_type'] = kind
      expect(IcAgent::Utils.to_request_id(data).unpack1('H*')).to eq(expected)
      expect(IcAgent::Utils.to_request_id(data.except('sender_info')).unpack1('H*')).not_to eq(expected)
    end
    expect { IcAgent::Utils.to_request_id(data.merge('sender_info' => nil)) }.to raise_error(IcAgent::ValueError)
  end

  it 'distinguishes the management update from certified subnet state' do
    types = JSON.parse(File.read('lib/ic_agent/interfaces/ic.json')).fetch('types')
    expect(types.fetch('ecdsa_curve').last).to include('secp256r1' => 'null')
    expect(types.fetch('subnet_metrics_result').last).to include('block_height' => 'nat')
    expect(IcAgent::Interface.new('ic').signature('subnet_metrics').first).to eq(:update_raw)
    management = IcAgent::Standards::Management.new(nil)
    %i[subnet_metrics sign_with_ecdsa].each do |method|
      expect { management.call(method) }.to raise_error(IcAgent::ProtocolError)
    end
  end
end
