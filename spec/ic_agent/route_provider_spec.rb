# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::RouteProvider do
  let(:hosts) { %w[https://a.example https://b.example] }
  let(:a) { instance_double(IcAgent::PersistentTransport, close: nil) }
  let(:b) { instance_double(IcAgent::PersistentTransport, close: nil) }
  let(:now) { 5.0 }
  let(:provider) { described_class.new(hosts, clock: -> { now }) { |url| url == hosts.first ? a : b } }
  let(:client) { IcAgent::Client.new(transport: provider, read_retries: 2) }
  let(:ok) { IcAgent::HttpTransport::Response.new(200, {}, 'ok'.b) }

  it 'accepts only explicit HTTPS origins' do
    [[], ['http://a.example'], ['https://user@a.example'], ['https://a.example/path']].each do |urls|
      expect { described_class.new(urls) }.to raise_error(ArgumentError)
    end
  end

  [429, 503, :disconnect].each do |status|
    it "switches reads after #{status}, then retries the recovered host" do
      expect(a).to receive(:request).once do
        raise IcAgent::TransportError if status == :disconnect

        IcAgent::HttpTransport::Response.new(status, {}, ''.b)
      end
      expect(b).to receive(:request).twice.and_return(ok)
      expect(client.query('aaaaa-aa', 'x'.b)).to eq('ok')
      expect(client.status).to eq('ok')
      allow(self).to receive(:now).and_return(100.0)
      expect(a).to receive(:request).and_return(ok)
      expect(client.status).to eq('ok')
    end
  end

  it 'keeps one submission and the same effective target and ID on recovery' do
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    request = nil
    expect(a).to receive(:request).once do |_, path, body:|
      expect(path).to eq('/api/v4/canister/2vxsx-fae/call')
      request = IcAgent::Utils.to_request_id(IcAgent::CBOR.decode(body).fetch('content'))
      raise IcAgent::TransportError
    end
    expect(b).to receive(:request).once do |_, path, body:|
      expect(path).to eq('/api/v3/canister/2vxsx-fae/read_state')
      expect(IcAgent::CBOR.decode(body).dig('content', 'paths', 0, 1)).to eq(request)
      raise IcAgent::ProtocolError
    end
    expect { agent.update_raw('aaaaa-aa', 'write', '', nil, '2vxsx-fae') }.to raise_error(IcAgent::UnknownOutcomeError) do |error|
      expect(error.request_id).to eq(request)
      expect { agent.resume_update('2vxsx-fae', error.request_id).wait }.to raise_error(IcAgent::ProtocolError)
    end
  end

  it 'keeps explicit hosts if certified discovery fails and closes each pool once' do
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    root = agent.root_key
    allow(IcAgent::SystemState).to receive(:api_boundary_nodes).and_raise(IcAgent::VerificationError)
    expect { provider.discover!(agent, 'aaaaa-aa') }.to raise_error(IcAgent::VerificationError)
    expect(agent.root_key).to equal(root)
    [a, b].each do |pool|
      expect(pool).to receive(:request).once.and_return(ok)
      expect(pool).to receive(:close).once
    end
    2.times { client.status }
    2.times { provider.close }
    expect { client.status }.to raise_error(IcAgent::TransportError)
  end

  it 'adds a certified host and retires it only after the active request ends' do
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    routes = described_class.new([hosts.first]) { |url| url == hosts.first ? a : b }
    allow(IcAgent::SystemState).to receive(:api_boundary_nodes).with(agent, 'aaaaa-aa')
      .and_return([{ 'domain' => 'b.example' }])
    routes.discover!(agent, 'aaaaa-aa')
    expect(a).to receive(:request).once.and_return(ok)
    routes.request(:get, '/')
    entered = Queue.new
    resume = Queue.new
    closed = false
    expect(b).to receive(:request).once do
      entered << true
      resume.pop
      ok
    end
    expect(b).to(receive(:close).once { closed = true })
    reader = Thread.new { routes.request(:get, '/') }
    Timeout.timeout(3) { entered.pop }
    routes.close
    expect(closed).to be(false)
    resume << true
    expect(reader.value).to eq(ok)
    expect(closed).to be(true)
  ensure
    resume&.push(true)
    reader&.join
  end
end

RSpec.describe 'Passive latency routing' do
  it 'learns from requests, explores again, and never replays a failed write' do
    clock = 0.0
    visited = []
    origins = %w[https://slow.example https://fast.example]
    provider = IcAgent::RouteProvider.new(origins, strategy: :latency, clock: -> { clock }) do |url|
      pool = Object.new
      pool.define_singleton_method(:close) {}
      pool.define_singleton_method(:request) do |_, path, **|
        visited << url
        raise IcAgent::TransportError if path.end_with?('/call')

        clock += url == origins.first ? 0.2 : 0.01
        IcAgent::HttpTransport::Response.new(200, {}, 'ok')
      end
      pool
    end
    client = IcAgent::Client.new(transport: provider, read_retries: 2)
    64.times { client.status }
    expect(visited.count(origins.first)).to eq(3)
    expect { client.submit('aaaaa-aa', 'x'.b * 32, ''.b) }.to raise_error(IcAgent::UnknownOutcomeError)
    expect(visited.size).to eq(65)
    client.status
    expect(visited.last).to eq(origins.first)
  ensure
    provider&.close
  end
end
