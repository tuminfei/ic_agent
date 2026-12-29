# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Chunk store request IDs' do
  let(:store) { 'rrkah-fqaaa-aaaaa-aaaaq-cai' }
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client) }
  let(:service) { IcAgent::Standards::Management.new(agent) }
  let(:calls) { [] }

  before do
    agent.define_singleton_method(:get_expiry_date) { 1_800_000_000_000_000_000 }
    allow(client).to receive(:submit) do |route, id, data|
      content = IcAgent::CBOR.decode(data).fetch('content')
      calls << [route, id, content.fetch('method_name'), content['nonce']]
      IcAgent::HttpTransport::Response.new(202, {}, ''.b)
    end
  end

  it 'preserves typed upload bytes and IDs across the hex adapter at fixed expiry' do
    agent.nonce_factory = -> { 'same'.b }
    envelopes = []
    allow(client).to receive(:submit) do |route, id, data|
      envelopes << [route, id, data]
      IcAgent::HttpTransport::Response.new(202, {}, ''.b)
    end
    legacy = agent.clone
    legacy.define_singleton_method(:submit_update) { |*a| super(*a) }
    old = IcAgent::Standards::Management.new(legacy)
    payload = [0, 128, 255].pack('C*')
    allow(IcAgent::Candid).to receive(:encode).and_call_original
    receipt = service.upload_chunk(store, payload)
    expect(receipt).to be_a(IcAgent::UpdateReceipt)
    expect(IcAgent::Candid).not_to have_received(:encode)
    expect(old.upload_chunk(store, payload).request_id).to eq(receipt.request_id)
    expect(envelopes.size).to eq(2)
    expect(envelopes.first).to eq(envelopes.last)
    expect { agent.submit_update(store, 'x', 'text', binary: true) }.to raise_error(ArgumentError)
  end

  it 'refreshes the inventory at fixed expiry without changing other update IDs' do
    agent.freeze
    first = service.stored_chunks(store)
    service.upload_chunk(store, 'one'.b)
    second = service.stored_chunks(store)
    expect(second.request_id).not_to eq(first.request_id)
    expect(calls.map(&:first)).to eq([store] * 3)
    expect(calls.map(&:last)).to match([a_kind_of(String), nil, a_kind_of(String)])
    expect(agent.nonce_factory).to be_nil
    expect(agent.resume_update(store, first.request_id).request_id).to eq(first.request_id)
    expect(calls.size).to eq(3)
  end

  it 'respects the configured factory and never falls back on factory failure' do
    values = ['one'.b, 'two'.b]
    agent.nonce_factory = -> { values.shift }
    2.times { service.stored_chunks(store) }
    expect { service.stored_chunks(store) }.to raise_error(ArgumentError)
    expect(calls.map(&:last)).to eq(['one'.b, 'two'.b])
  end

  it 'checks cancellation again after signing and before any network write' do
    cancelled = false
    agent.nonce_factory = lambda do
      cancelled = true
      'nonce'.b
    end
    expect { agent.submit_update(store, 'x', '', cancelled: -> { cancelled }) }.to raise_error(IcAgent::TimeoutError) do |e|
      expect(e.request_id).to be_nil
    end
    expect(calls).to be_empty
  end

  it 'rejects ambiguous input modes and invalid cancellation callbacks before signing' do
    expect { agent.submit_update(store, 'x', '00'.b, binary: 'false') }.to raise_error(ArgumentError)
    expect { agent.submit_update(store, 'x', '', cancelled: false) }.to raise_error(ArgumentError)
    expect(calls).to be_empty
  end
end
