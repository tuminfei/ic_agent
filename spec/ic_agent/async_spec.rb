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

  it 'pins the client, route, and verification root across a delayed wait' do
    route = +'2vxsx-fae'
    original = agent.root_key
    expect(client).to receive(:submit).once.and_return(pending)
    expect(client).to receive(:read_state).once do |target, data|
      expect(target).to eq('2vxsx-fae')
      id = IcAgent::CBOR.decode(data)['content']['paths'].first.last
      status = [2, 'status'.b, [3, 'replied'.b]]
      reply = [2, 'reply'.b, [3, 'ok'.b]]
      tree = [2, 'request_status'.b, [2, id, [1, reply, status]]]
      cbor = IcAgent::CBOR
      cert = cbor.encode(cbor::Tagged.new(55_799, { 'tree' => tree }))
      cbor.encode(cbor::Tagged.new(55_799, { 'certificate' => cert }))
    end
    verifier = instance_double(IcAgent::Certification)
    expect(IcAgent::Certification).to receive(:new).with(original).once.and_return(verifier)
    expect(verifier).to receive(:verify!).once.and_return(true)
    receipt = agent.submit_update(*args, nil, route)
    route.clear
    agent.client = nil
    agent.root_key = 'wrong'.b
    expect(receipt.request_id).to be_frozen
    expect(receipt.inspect).to eq('#<IcAgent::UpdateReceipt>')
    expect { receipt.wait(timeout: 0) }.to raise_error(IcAgent::UnknownOutcomeError)
    expect { receipt.wait(cancelled: -> { true }) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id).to eq(receipt.request_id)
    end
    expect(2.times.map { Thread.new { receipt.wait } }.map(&:value)).to eq(%w[ok ok])
    expect(receipt.wait(timeout: 0)).to eq('ok')
  end

  it 'cancels between pending reads and permits later recovery' do
    id = 'i'.b * 32
    stop = false
    allow(agent).to receive(:request_status_raw) do
      stop = true
      ['processing', nil]
    end
    receipt = agent.resume_update('aaaaa-aa', id)
    expect { receipt.wait(cancelled: -> { stop }) }.to raise_error(IcAgent::UnknownOutcomeError, /cancelled/)
    expect(receipt.request_id).to eq(id)
  end

  it 'cancels a follower without interrupting the active reader' do
    started = Queue.new
    release = Queue.new
    allow(agent).to receive(:request_status_raw) do
      started << true
      release.pop
      ['replied', nil]
    end
    expect(agent).to receive(:terminal_result).once.and_return(['replied', 'ok'.b])
    receipt = agent.resume_update('aaaaa-aa', 'i'.b * 32)
    leader = Thread.new { receipt.wait(timeout: 10) }
    begin
      Timeout.timeout(5) { started.pop }
      checks = 0
      expect { receipt.wait(timeout: 3, cancelled: -> { (checks += 1) > 2 }) }
        .to raise_error(IcAgent::UnknownOutcomeError, /cancelled/)
    ensure
      release << true
      leader.join
    end
    expect(leader.value).to eq('ok')
    expect(receipt.wait(cancelled: -> { false })).to eq('ok')
  end

  it 'recovers a lost response with the original binary ID and never posts again' do
    original = nil
    expect(client).to receive(:submit).once do |_, id, _|
      original = id
      raise IcAgent::TransportError
    end
    expect { agent.submit_update(*args) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id).to eq(original)
    end
    expect(client).to receive(:read_state).once do |_, data|
      expect(IcAgent::CBOR.decode(data)['content']['paths']).to eq([['request_status', original]])
      raise IcAgent::TransportError
    end
    expect { agent.resume_update(args.first, original).wait }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id).to eq(original)
    end
    expect { agent.resume_update(args.first, 'invalid') }.to raise_error(ArgumentError)
  end

  it 'limits in-flight queries, preserves indices and joins its workers' do
    reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, verify_query_signatures: false)
    workers = Queue.new
    gate = Queue.new
    allow(client).to receive(:query) do |_, data|
      method = IcAgent::CBOR.decode(data)['content']['method_name']
      workers << Thread.current
      gate.pop if method == 'slow'
      gate << true if method == 'fast'
      raise IcAgent::ProtocolError if method == 'bad'

      body = { 'status' => 'replied', 'reply' => { 'arg' => method.b } }
      IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, body))
    end
    inputs = %w[slow fast bad].map { |name| [args.first, name, args.last] }
    results = reader.query_many(inputs, concurrency: 2, timeout: 10)
    expect(results.map(&:index)).to eq([0, 1, 2])
    expect(results.map(&:value)).to eq(['slow', 'fast', nil])
    expect(results.last.error).to be_a(IcAgent::ProtocolError)
    threads = Array.new(3) { workers.pop(true) }.uniq
    expect(threads.size).to eq(2)
    expect(threads.none?(&:alive?)).to be(true)
  end

  it 'never submits expired work and keeps signature verification on for batches' do
    expect(client).to receive(:query).once.and_return(IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, {})))
    expect(agent.query_many([args], timeout: 0).first.error).to be_a(IcAgent::TimeoutError)
    expect(agent.query_many([args]).first.error).to be_a(IcAgent::VerificationError)
    expect { agent.query_many([args], concurrency: 0) }.to raise_error(ArgumentError)
    expect(agent.query_many([])).to eq([])
  end

  it 'preserves positional returns and routes for legacy query_raw overrides' do
    legacy = Class.new(IcAgent::Agent) do
      def query_raw(id, method_name, hex, returns = nil, route = nil)
        [id, method_name, hex, returns, route]
      end
    end
    reader = legacy.new(IcAgent::Identity.anonymous, client)
    inputs = [args, args + [:text], args + [nil, '2vxsx-fae']]
    results = reader.query_many(inputs)
    expect(results.map(&:error)).to eq([nil, nil, nil])
    expect(results.map(&:value)).to eq([args + [nil, nil], args + [:text, nil], inputs.last])
  end

  it 'bounds a legacy override and cancels before invoking it' do
    calls = Queue.new
    legacy = Class.new(IcAgent::Agent) do
      define_method(:query_raw) do |*positional|
        calls << positional
        sleep 1
        'late'
      end
    end
    reader = legacy.new(IcAgent::Identity.anonymous, client)
    cancelled = reader.query_many([args], cancelled: -> { true })
    expect(cancelled.first.error).to be_a(IcAgent::TimeoutError)
    expect(calls).to be_empty
    timed = reader.query_many([args], timeout: 0.1)
    expect(timed.first.error).to be_a(IcAgent::TimeoutError)
    expect(calls.pop(true)).to eq(args)
  end

  it 'forwards only supported query keywords to a partial override' do
    reader = Class.new(IcAgent::Agent) do
      def query_raw(*args, timeout:)
        [args, timeout]
      end
    end.new(IcAgent::Identity.anonymous, client)
    result = reader.query_many([args], timeout: 3).first
    expect(result.error).to be_nil
    expect(result.value.first).to eq(args)
    expect(result.value.last).to be_between(0, 3)
  end
end
