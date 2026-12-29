# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Typed operations' do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client, verify_query_signatures: false) }
  let(:target) { 'ryjl3-tyaaa-aaaaa-aaaba-cai' }
  let(:did) { 'service : { put : (nat) -> (nat); get : (nat) -> (nat) query; emit : () -> () oneway }' }
  let(:actor) { IcAgent::Actor.new(agent, target, did) }
  let(:pool) { IcAgent::QueryPool.new(concurrency: 1) }

  after { expect(pool.close).to be(true) }

  it 'submits once and preserves the ID on cancellation and recovery' do
    expect(client).to receive(:submit).once.and_return(IcAgent::HttpTransport::Response.new(202, {}, ''.b))
    receipt = actor.submit_update(:put, 7)
    expect(receipt.effective_id).to eq(target)
    expect(receipt.inspect).to eq('#<IcAgent::TypedReceipt>')
    handle = receipt.wait_async(pool: pool, cancelled: -> { true })
    expect { handle.value }.to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id).to eq(receipt.request_id) }
    expect(actor.resume_update(:put, request_id: receipt.request_id).request_id).to eq(receipt.request_id)
    expect { actor.submit_update(:get, 1) }.to raise_error(ArgumentError)
    expect { actor.submit_update(:emit) }.to raise_error(ArgumentError)
    expect { actor.submit_update(:put, 1, options: IcAgent::CallOptions.new(timeout: 0)) }.to raise_error(IcAgent::TimeoutError)
  end

  it 'decodes a terminal result and retains it after local cancellation' do
    receipt = IcAgent::TypedReceipt.new(IcAgent::UpdateReceipt.new('a'.b * 32, target, nil) { [{ 'value' => 42 }] })
    expect(receipt.wait_async(pool: pool).value).to eq([42])
    expect(receipt.wait).to eq([42])
    pool.close
    expect { receipt.wait_async(pool: pool) }.to raise_error(IcAgent::AgentError) { |e| expect(e.request_id).to eq(receipt.request_id) }
  end

  it 'reports deadline and cancellation per slot without sending a request' do
    [IcAgent::CallOptions.new(timeout: 0), IcAgent::CallOptions.new(cancelled: -> { true })].each do |options|
      rows = actor.query_many([[:get, 1], [:get, 2]], pool: pool, options: options)
      expect(rows.map(&:error)).to all(be_a(IcAgent::TimeoutError))
    end
  end

  it 'returns indexed queue saturation while a worker is occupied' do
    small = IcAgent::QueryPool.new(concurrency: 1, capacity: 1)
    ready = Queue.new
    stop = Queue.new
    opts = IcAgent::CallOptions.new
    small.send(:schedule, opts) { ready << true; stop.pop }
    ready.pop
    small.send(:schedule, opts) { nil }
    result = actor.query_many([[:get, 1]], pool: small).first
    expect(result.error).to be_a(IcAgent::AgentError)
    expect(result.index).to eq(0)
  ensure
    stop << true
    small.close
  end

  it 'validates the whole batch before sending, then returns indexed partial results' do
    expect { actor.query_many([[:get, 1], [:put, 2]], pool: pool) }.to raise_error(ArgumentError)
    expect { actor.query_many([[]], pool: pool) }.to raise_error(ArgumentError)
    count = 0
    expect(client).to receive(:query).twice do |_, wire|
      count += 1
      raise IOError if count == 2

      bytes = IcAgent::CBOR.decode(wire).fetch('content').fetch('arg')
      IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'status' => 'replied', 'reply' => { 'arg' => bytes } }))
    end
    rows = actor.query_many([[:get, 1], [:get, 2]], pool: pool)
    expect(rows.map(&:index)).to eq([0, 1])
    expect(rows.first.value).to eq([1])
    expect(rows.last.error).to be_a(IcAgent::TransportError)
    pool.close
    expect(actor.query_many([[:get, 1]], pool: pool).first.error).to be_a(IcAgent::AgentError)
  end

  it 'keeps opaque bytes out of typed replies and preserves the submission ID' do
    raw = 'opaque'.b
    id = 'r'.b * 32
    receipt = IcAgent::TypedReceipt.new(IcAgent::UpdateReceipt.new(id, target, nil) { raw })
    [-> { receipt.wait }, -> { receipt.wait_async(pool: pool).value }].each do |read|
      expect(&read).to raise_error(IcAgent::DecodeError) do |error|
        expect(error.request_id).to eq(id)
        expect(error.message).not_to include(raw)
      end
    end
    reply = { 'status' => 'replied', 'reply' => { 'arg' => raw } }
    expect(client).to receive(:query).once.and_return(IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, reply)))
    expect(actor.query_many([[:get, 1]], pool: pool).first.error).to be_a(IcAgent::DecodeError)
  end

  it 'pins the identity and destination before encoding mutable input' do
    original = target.dup
    mutable = IcAgent::Actor.new(agent, original, did)
    expect(client).to receive(:submit).once.and_return(IcAgent::HttpTransport::Response.new(202, {}, ''.b))
    allow(IcAgent::Candid).to receive(:encode_bytes).and_wrap_original do |call, args|
      original.replace('qhbym-qaaaa-aaaaa-aaafq-cai')
      agent.identity = nil
      call.call(args)
    end
    expect(mutable.submit_update(:put, 1).effective_id).to eq(target)
  end

  it 'checks terminal state without network or queue on zero timeout' do
    id = 'r'.b * 32
    bytes = IcAgent::Candid.encode_bytes([{ type: IcAgent::Candid::BaseTypes.nat, value: 42 }])
    local = lambda do |terminal|
      receipt = agent.send(:build_receipt, target, id, nil, terminal)
      IcAgent::TypedReceipt.new(receipt).wait_async(pool: pool, timeout: 0)
    end
    ready = local.call(['replied', bytes])
    expect(ready.inspect).to eq('#<IcAgent::TypedReceipt::Wait>')
    expect(ready.cancel).to be(false)
    expect(ready.value).to eq([42])
    expect { local.call(['rejected', 'denied', 4]).value }.to raise_error(IcAgent::RejectError)
    expect { local.call(nil).value }.to raise_error(IcAgent::UnknownOutcomeError)
  end
end
