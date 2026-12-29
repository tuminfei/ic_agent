# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'typed asynchronous reads' do
  let(:pool) { IcAgent::QueryPool.new(concurrency: 1, capacity: 2) }
  let(:id) { 'ryjl3-tyaaa-aaaaa-aaaba-cai' }
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client, verify_query_signatures: false) }

  after { expect(pool.close).to be(true) }

  it 'keeps separate signatures, typed values and reserved method names' do
    allow(client).to receive(:query) do |_, wire, **_options|
      body = IcAgent::CBOR.decode(wire)
      body = body.value if body.is_a?(IcAgent::CBOR::Tagged)
      reply = { 'arg' => body.fetch('content').fetch('arg') }
      IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'status' => 'replied', 'reply' => reply }))
    end
    [['text', 'abc'], ['nat', 42], ['blob', [0, 255]], ['opt vec nat', [[3, 4]]]].each do |type, arg|
      actor = IcAgent::Actor.new(agent, id, "service : { class : (#{type}) -> (#{type}) query }")
      expect(actor.class).to eq(IcAgent::Actor)
      expect(actor.query_async(:class, arg, pool: pool).value).to eq(actor.invoke(:class, arg))
    end
  end

  it 'rejects updates and expired budgets before dispatch' do
    actor = IcAgent::Actor.new(agent, id, 'service : { put : () -> (); read : () -> () query }')
    expect { actor.query_async(:put, pool: pool) }.to raise_error(ArgumentError)
    expect { actor.query_async(:read, pool: pool, options: IcAgent::CallOptions.new(timeout: 0)) }.to raise_error(IcAgent::TimeoutError)
  end

  it 'keeps call_arguments callable and refuses to bypass custom synchronous adapters' do
    allow(agent).to receive(:query_raw).and_return([])
    actor = IcAgent::Actor.new(agent, id, 'service : { call_arguments : () -> () query }')
    expect(actor.call_arguments).to eq([])
    expect { actor.query_async(:call_arguments, pool: pool) }.to raise_error(ArgumentError)
  end
end
