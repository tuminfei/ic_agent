# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Instrumentation do
  let(:events) { [] }
  let(:wire) { double('transport') }
  let(:client) { IcAgent::Client.new(observer: events.method(:push), transport: wire, read_retries: 1) }
  let(:id) { 'aaaaa-aa' }

  it 'isolates pool events from observer failures' do
    observer = ->(event) { events << event; raise 'observer failed' }
    pool = IcAgent::PersistentTransport.new('https://example.test', observer: observer)
    allow(pool).to receive(:connect).and_raise(IOError)
    expect { pool.request(:get, '/') }.to raise_error(IcAgent::TransportError)
    expect(events.map { |e| [e[:phase], e[:completed]] }).to eq([[:pool_wait, true], [:connect, false]])
  ensure
    pool&.close
  end

  it 'reports phases without leaking request or response fields' do
    body = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'status' => 'replied', 'reply' => { 'arg' => 'ok'.b } }))
    allow(wire).to receive(:request).and_return(IcAgent::HttpTransport::Response.new(503, {}, ''),
                                                IcAgent::HttpTransport::Response.new(200, {}, body))
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, observer: events.method(:push), verify_query_signatures: false)
    expect(agent.query_many([[id, 'private', '4449444c0000']]).first.value).to eq('ok')
    expect(events.map { |e| e[:phase] }).to eq(%i[queue http retry http decode])
    events.each do |event|
      expect(event.keys).to contain_exactly(:phase, :seconds, :completed)
      expect(event).to be_frozen
      expect(event[:seconds]).to be >= 0
    end
  end

  it 'keeps failed transport outcomes and reports the failure' do
    allow(wire).to receive(:request).and_raise(IcAgent::TransportError, 'lost')
    expect { client.submit(id, 'original', 'secret') }.to raise_error(IcAgent::UnknownOutcomeError)
    expect(events.one? { |e| !e[:completed] }).to be(true)
  end

  it 'never retries a successful submission if the observer fails' do
    c = IcAgent::Client.new(transport: wire, observer: ->(_) { raise 'observer' })
    expect(wire).to receive(:request).once.and_return(IcAgent::HttpTransport::Response.new(202, {}, ''))
    expect(c.call(id, 'original', 'secret')).to eq('original')
  end
end
