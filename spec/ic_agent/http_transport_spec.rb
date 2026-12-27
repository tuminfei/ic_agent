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
    stubs.post('/api/v2/canister/aaaaa-aa/query') do |env|
      expect(env.body).to eq(bytes)
      [statuses.shift, {}, bytes]
    end
    expect(client.query('aaaaa-aa', bytes)).to eq(bytes)
    expect(statuses).to be_empty
  end

  it 'stops after the configured number of read attempts' do
    count = 0
    stubs.post('/api/v2/canister/aaaaa-aa/read_state') do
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
      stubs.post('/api/v2/canister/aaaaa-aa/call') do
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
    stubs.post('/api/v2/canister/aaaaa-aa/call') { [202, {}, nil] }
    expect(client.call('aaaaa-aa', 'original'.b, bytes)).to eq('original'.b)
  end
end
