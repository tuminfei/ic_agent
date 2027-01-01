# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::HttpTransport do
  let(:stubs) { Faraday::Adapter::Test::Stubs.new }
  let(:connection) { Faraday.new(url: 'http://localhost') { |f| f.adapter :test, stubs } }
  let(:transport) { described_class.new('http://localhost', connection: connection, open_timeout: 2, read_timeout: 7) }
  let(:client) { IcAgent::Client.new(transport: transport, read_retries: 2) }
  let(:bytes) { "\x00\x80\xff".b.freeze }

  after { stubs.verify_stubbed_calls }

  it 'preserves bytes, headers and status and separates the two timeouts' do
    stubs.post('/fixture') do |env|
      expect(env.body).to eq(bytes)
      expect(env.request_headers['Content-Type']).to eq('application/cbor')
      expect([env.request.open_timeout, env.request.read_timeout]).to eq([2, 7])
      [503, { 'Retry-After' => '3' }, bytes.dup.force_encoding('UTF-8')]
    end
    response = transport.request(:post, '/fixture', body: bytes)
    expect([response.status, response.headers['Retry-After']]).to eq([503, '3'])
    expect(response.body.encoding).to eq(Encoding::BINARY)
    expect(response.body).to eq(bytes)
  end

  it 'applies status timeout as a request option without printing bytes or adding URL parameters' do
    stubs.get('/api/v2/status') do |env|
      expect(env.url.query).to be_nil
      expect(env.request.read_timeout).to eq(4)
      [200, {}, bytes]
    end
    expect { expect(client.status(timeout: 4)).to eq(bytes) }.not_to output.to_stdout
  end

  it 'bounds read retries across 429 and 503 and keeps the request body unchanged' do
    statuses = [429, 503, 200]
    stubs.post('/api/v3/canister/aaaaa-aa/query') do |env|
      expect(env.body).to eq(bytes)
      [statuses.shift, {}, bytes]
    end
    expect(client.query('aaaaa-aa', bytes)).to eq(bytes)
    expect(statuses).to be_empty
  end

  it 'stops after the configured number of read attempts' do
    count = 0
    stubs.post('/api/v3/canister/aaaaa-aa/read_state') do
      count += 1
      raise Faraday::TimeoutError, 'private-body'
    end
    expect { client.read_state('aaaaa-aa', bytes) }.to raise_error(IcAgent::TimeoutError) do |error|
      expect(error.full_message).not_to include('private-body')
    end
    expect(count).to eq(3)
  end

  it 'does not retry by default or expose an HTTP error body' do
    count = 0
    stubs.get('/api/v2/status') do
      count += 1
      [503, {}, 'private-body']
    end
    expect { IcAgent::Client.new(transport: transport).status }.to raise_error(IcAgent::ProtocolError, 'Read HTTP status 503')
    expect(count).to eq(1)
  end

  [429, 503, :disconnect].each do |failure|
    it "never retries an update after #{failure}" do
      count = 0
      stubs.post('/api/v4/canister/aaaaa-aa/call') do
        count += 1
        raise Faraday::ConnectionFailed, 'private-body' if failure == :disconnect

        [failure, {}, 'private-body']
      end
      expect { client.call('aaaaa-aa', 'original'.b, bytes) }.to raise_error(IcAgent::UnknownOutcomeError) do |error|
        expect(error.request_id).to eq('original'.b)
        expect(error.full_message).not_to include('private-body')
      end
      expect(count).to eq(1)
    end
  end

  it 'preserves the client request ID on acceptance' do
    stubs.post('/api/v4/canister/aaaaa-aa/call') { [202, {}, nil] }
    expect(client.call('aaaaa-aa', 'original'.b, bytes)).to eq('original'.b)
  end
end

RSpec.describe IcAgent::PersistentTransport do
  let(:pool) { described_class.new('https://example.invalid', size: 1) }
  let(:client) { IcAgent::Client.new(transport: pool, read_retries: 2) }

  def session
    http = instance_double(Net::HTTP, started?: true)
    allow(http).to receive(:use_ssl=).with(true)
    allow(http).to receive(:open_timeout=).with(30)
    expect(http).to receive(:max_retries=).with(0)
    allow(http).to receive(:read_timeout=)
    allow(http).to receive(:write_timeout=)
    expect(http).to receive(:start).once.and_return(http)
    expect(http).to receive(:finish).once
    http
  end

  def reply
    response = instance_double(Net::HTTPResponse, code: '200', body: "\xff".b)
    allow(response).to receive(:each_header).and_return({}.each)
    response
  end

  it 'reuses one session and closes even when called twice' do
    http = session
    expect(Net::HTTP).to receive(:new).once.and_return(http)
    expect(http).to receive(:request).twice.and_return(reply)
    2.times { expect(client.status).to eq("\xff".b) }
    2.times { pool.close }
    expect { client.status }.to raise_error(IcAgent::TransportError, /closed/)
  end

  it 'discards a failed write connection without replay and returns the slot' do
    failed = session
    replacement = session
    expect(Net::HTTP).to receive(:new).twice.and_return(failed, replacement)
    expect(failed).to receive(:request).once.and_raise(EOFError)
    expect(replacement).to receive(:request).once.and_return(reply)
    expect { client.submit('aaaaa-aa', 'id', 'body') }.to raise_error(IcAgent::UnknownOutcomeError)
    expect(client.status).to eq("\xff".b)
    pool.close
  end

  [Net::HTTPHeaderSyntaxError, Zlib::DataError].each do |error|
    it "retains the submitted ID on #{error} without a second attempt" do
      http = session
      expect(Net::HTTP).to receive(:new).once.and_return(http)
      expect(http).to receive(:request).once.and_raise(error)
      expect { client.submit('aaaaa-aa', 'id', 'body') }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
        expect(e.request_id).to eq('id')
        expect(e.cause_class).to eq(error)
      end
      pool.close
    end
  end

  def cancel_while_queued
    slots = pool.instance_variable_get(:@slots)
    held = slots.pop
    cancelled = false
    options = IcAgent::CallOptions.new(cancelled: -> { cancelled }, timeout: 5)
    worker = Thread.new do
      yield options
    rescue IcAgent::Error => e
      e
    end
    Timeout.timeout(2) { Thread.pass until slots.num_waiting.positive? }
    cancelled = true
    expect(worker.join(1)).to eq(worker)
    worker.value
  ensure
    worker&.kill&.join
    slots << held if held
  end

  it 'cancels a queued query before checkout' do
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    error = cancel_while_queued do |options|
      IcAgent::Actor.new(agent, 'aaaaa-aa', 'service : { get : () -> () query; }', options: options).get
    end
    expect(error).to be_a(IcAgent::TimeoutError)
  ensure
    pool.close
  end

  it 'can cancel a pooled status read while preserving the original write ID' do
    rid = nil
    expect(client).to receive(:submit).once do |_, id, _|
      rid = id
      IcAgent::HttpTransport::Response.new(202, {}, ''.b)
    end
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    error = cancel_while_queued do |options|
      IcAgent::Actor.new(agent, 'aaaaa-aa', 'service : { save : () -> (); }', options: options).save
    end
    expect(error).to be_a(IcAgent::UnknownOutcomeError)
    expect(error.request_id).to eq(rid)
  ensure
    pool.close
  end

  it 'cancels a queued update without sending it or consuming the slot' do
    routes = IcAgent::RouteProvider.new(['https://example.invalid']) { pool }
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new(transport: routes))
    http = session
    expect(Net::HTTP).to receive(:new).once.and_return(http)
    expect(http).to receive(:request).once.with(an_instance_of(Net::HTTP::Get)).and_return(reply)
    error = cancel_while_queued do |options|
      IcAgent::Actor.new(agent, 'aaaaa-aa', 'service : { save : () -> (); }', options: options).save
    end
    expect(error).to be_a(IcAgent::TimeoutError)
    expect(error.request_id).to be_nil
    expect(client.status).to eq("\xff".b)
  ensure
    routes&.close
  end

  it 'validates the origin and capacity' do
    expect { described_class.new('file:///tmp') }.to raise_error(ArgumentError)
    expect { described_class.new('https://example.invalid', size: 0) }.to raise_error(ArgumentError)
  end
end

RSpec.describe 'Pooled HTTP response limits' do
  let(:pool) { IcAgent::PersistentTransport.new('https://example.invalid', size: 1, max_response_bytes: 3) }
  let(:http) { double(started?: true, finish: nil, :read_timeout= => nil, :write_timeout= => nil) }
  let(:response) { double(code: '200', each_header: {}.each) }

  before do
    allow(pool).to receive(:connect).and_return(http)
    allow(http).to receive(:request).and_yield(response).and_return(response)
  end

  after { pool.close }

  it 'keeps exact-size chunks binary' do
    allow(response).to receive(:read_body).and_yield("a\xff".b).and_yield('b')
    expect(pool.request(:get, '/').body).to eq("a\xffb".b)
  end

  it 'discards a connection at the first oversized chunk and releases the slot' do
    expect(http).to receive(:finish).twice
    allow(response).to receive(:read_body).and_yield('abc').and_yield('d')
    expect { pool.request(:get, '/') }.to raise_error(IcAgent::ResponseLimitError)
    allow(response).to receive(:read_body).and_yield('ok')
    expect(pool.request(:get, '/').body).to eq('ok')
  end

  it 'handles a stalled read as a transport timeout' do
    allow(response).to receive(:read_body).and_raise(Net::ReadTimeout)
    expect { pool.request(:get, '/') }.to raise_error(IcAgent::TimeoutError)
  end
end
