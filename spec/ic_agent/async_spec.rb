# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Agent concurrency' do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client) }
  let(:args) { ['aaaaa-aa', 'increment', '4449444c0000'] }
  let(:pending) { IcAgent::HttpTransport::Response.new(202, {}, ''.b) }

  it 'takes exactly one binary nonce per update even with identical expiry and payload' do
    allow(agent).to receive(:get_expiry_date).and_return(123)
    nonces = ["\x00".b, "\xff".b * 32]
    agent.nonce_factory = -> { nonces.shift }
    ids = []
    expect(client).to receive(:submit).twice do |_, id, data|
      content = IcAgent::CBOR.decode(data).fetch('content')
      expect(content.fetch('nonce')).to eq(ids.empty? ? "\x00".b : "\xff".b * 32)
      expect(content.fetch('ingress_expiry')).to eq(123)
      ids << id
      pending
    end
    2.times { expect { agent.update_raw(*args, timeout: 0) }.to raise_error(IcAgent::UnknownOutcomeError) }
    expect(ids.uniq.size).to eq(2)
    expect(nonces).to be_empty
  end

  it 'fails before submission on invalid nonces and redacts callback errors' do
    expect(client).not_to receive(:submit)
    [nil, ''.b, 'text', 'a'.b * 33].each do |value|
      agent.nonce_factory = -> { value }
      expect { agent.update_raw(*args) }.to raise_error(ArgumentError)
    end
    agent.nonce_factory = -> { raise 'private' }
    expect { agent.update_raw(*args) }.to raise_error(ArgumentError) { |e| expect(e.cause).to be_nil }
  end

  it 'counts signing against a positive deadline and sends nothing after expiry' do
    expect(client).not_to receive(:submit)
    agent.nonce_factory = -> { sleep 1; 'x'.b }
    expect { agent.update_raw(*args, timeout: 0.03) }.to raise_error(IcAgent::TimeoutError)
  end
end
