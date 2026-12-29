# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::QueryPool do
  let(:pool) { described_class.new(concurrency: 1, capacity: 1) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, instance_double(IcAgent::Client)) }
  let(:gate) { Queue.new }
  let(:started) { Queue.new }
  let(:args) { ['aaaaa-aa', 'get', '4449444c0000'] }

  def block_worker
    signal = started
    release = gate
    agent.define_singleton_method(:query_raw) do |_, _, arg, *_, **options|
      signal << true
      release.pop
      options[:cancelled].call ? :cancelled : arg
    end
    result = agent.query_async(*args, pool: pool)
    raise 'Worker did not start' unless started.pop(timeout: 2)

    result
  end

  after do
    gate.close
    expect(pool.close).to be(true)
  end

  it 'bounds backlog, separates wait timeout and captures the submitted arguments' do
    first = block_worker
    arg = +'abcdef'
    second = agent.query_async(*args.take(2), arg, pool: pool)
    arg.clear
    expect { agent.query_async(*args, pool: pool) }.to raise_error(IcAgent::AgentError, /full/)
    expect { first.value(timeout: 0) }.to raise_error(IcAgent::TimeoutError)
    gate.close
    expect(second.value).to eq('abcdef')
    expect(first.value).to eq(args.last)
    expect(first.cancel).to be(false)
    expect(second.inspect + pool.inspect).not_to include('abcdef')
  end

  it 'cancels both active and queued reads and reports bounded shutdown' do
    first = block_worker
    second = agent.query_async(*args, pool: pool)
    expect(pool.close(timeout: 0)).to be(false)
    [first, second].each { |handle| expect { handle.value }.to raise_error(IcAgent::TimeoutError, /cancelled/) }
    expect { agent.query_async(*args, pool: pool) }.to raise_error(IcAgent::AgentError, /closed/)
  end

  it 'propagates query errors, expiry and cancellation without terminating the worker' do
    agent.define_singleton_method(:query_raw) { |*| raise IcAgent::VerificationError, 'proof' }
    expect { agent.query_async(*args, pool: pool).value }.to raise_error(IcAgent::VerificationError)
    expect { agent.query_async(*args, pool: pool, options: IcAgent::CallOptions.new(timeout: 0)).value }
      .to raise_error(IcAgent::TimeoutError)
    pool.close
    fresh = described_class.new(concurrency: 1)
    [-> { true }, -> { raise 'private' }].each do |stop|
      handle = agent.query_async(*args, pool: fresh, options: IcAgent::CallOptions.new(cancelled: stop))
      expect { handle.value }.to raise_error(IcAgent::AgentError, /cancelled|failed/)
    end
    expect { described_class.new(capacity: 0) }.to raise_error(ArgumentError)
    expect { agent.query_async(*args, pool: nil) }.to raise_error(ArgumentError)
  ensure
    fresh&.close
  end

  it 'accepts explicit cancellation' do
    h = block_worker
    expect(h.cancel).to be(true)
    expect { h.value }.to raise_error(IcAgent::TimeoutError)
  end

  it 'does not expose callback messages through the handle' do
    options = IcAgent::CallOptions.new(cancelled: -> { raise ArgumentError, 'private caller data' })
    expect { agent.query_async(*args, pool: pool, options: options).value }.to raise_error(IcAgent::AgentError) do |e|
      expect(e.message).not_to include('private')
      expect(e.cause_class).to eq(ArgumentError)
    end
  end
end
