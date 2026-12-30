# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::PublicCanisters do
  let(:agent) { double('query adapter') }
  let(:catalog) { described_class.new(agent, network: :ic) }

  it 'routes only the NNS read and handles absence' do
    expect(agent).to receive(:query_raw).with('rrkah-fqaaa-aaaaa-aaaaq-cai', 'get_proposal_info',
                                              anything, anything, 'rrkah-fqaaa-aaaaa-aaaaq-cai')
      .and_return([{ 'value' => [] }])
    expect(catalog.proposal_info(123)).to be_nil
    expect { catalog.proposal_info(-1) }.to raise_error(ArgumentError)
  end

  it 'builds two bounded proxy requests without contacting a service' do
    rate = catalog.exchange_rate_request(base: 'ICP', quote: 'USD', timestamp: 0, max_cycles: 10)
    expect(rate.canister).to eq(catalog.oracle.fetch(:xrc)['canister'])
    args = { address: '0x' + 'a' * 40, from: 1, to: 500, max_cycles: 1 }
    logs = catalog.evm_logs_request(**args)
    expect(logs.canister).to eq(catalog.rpc.fetch(:evm)['canister'])
    expect(logs.arguments).to be_frozen
    expect(IcAgent::Candid.decode_bytes(logs.arguments).size).to eq(3)
    expect(IcAgent::Candid.decode_bytes(rate.arguments).size).to eq(1)
    expect { catalog.evm_logs_request(**args.merge(to: 501)) }.to raise_error(ArgumentError)
    expect { catalog.evm_logs_request(**args.merge(max_cycles: 0)) }.to raise_error(ArgumentError)
    expect { catalog.exchange_rate_request(base: 'ICP', quote: 'usd', max_cycles: 1) }.to raise_error(ArgumentError)
  end
end
