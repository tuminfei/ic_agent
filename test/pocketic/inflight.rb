# frozen_string_literal: true

# ICP-065 experiment only. Never loaded by the gem. A batch owns its flights;
# each query still decodes and verifies its own certificate and node signature.
module InflightExperiment
  class Flights
    def initialize(observer = nil)
      @observer = observer
      @pending = {}
      @lock = Mutex.new
    end

    def fetch(key, budget)
      Thread.handle_interrupt(Exception => :never) do
        leader = false
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC) if @observer
        slot = @lock.synchronize do
          IcAgent::Instrumentation.emit(@observer, :lock, started, true) if @observer
          @pending[key] ||= begin
            leader = true
            { signal: ConditionVariable.new }
          end
        end
        unless leader
          return Thread.handle_interrupt(Exception => :immediate) do
            loop do
              budget&.call
              done = @lock.synchronize do
                unless slot[:done]
                  IcAgent::Instrumentation.measure(@observer, :follower_wait) { slot[:signal].wait(@lock, 0.02) }
                end
                slot[:done]
              end
              break if done
            end
            budget&.call
            slot[:bytes] || yield
          end
        end

        begin
          bytes = Thread.handle_interrupt(Exception => :immediate) { yield.b.freeze }
        ensure
          @lock.synchronize do
            @pending.delete(key)
            slot[:bytes] = bytes
            slot[:done] = true
            slot[:signal].broadcast
          end
        end
      end
    end
  end

  attr_accessor :wave_workers

  def query_many(requests, **options)
    return super if options[:concurrency] == 1 || (requests.is_a?(Array) && requests.size <= 1)

    batch = clone(freeze: false)
    batch.instance_variable_set(:@flights, Flights.new(@observer))
    if @wave_workers
      # All requests in the profile have the same immutable agent configuration.
      batch.instance_variable_set(:@group, [@identity.sender.bytes.b.freeze, @root_key,
                                            @client.object_id, @identity.object_id, @native_bls.object_id,
                                            @verify_query_signatures].freeze)
      return @wave_workers.run(IcAgent::QueryBatch.new(batch, requests, options.fetch(:concurrency),
                                                      IcAgent::DEFAULT_POLL_TIMEOUT_SECS, nil, @observer))
    end
    IcAgent::Agent.instance_method(:query_many).bind_call(batch, requests, **options)
  end

  def read_state_raw(id, paths, verify = true)
    return super unless @flights && !verify && paths == [['subnet']]

    @share_subnet = true
    super
  ensure
    @share_subnet = false
  end

  # Each operation owns its clone. Share only the frozen HTTP response body.
  def read_state_endpoint(id, data)
    return super unless @share_subnet

    group = @group || [@identity.sender.bytes.b.freeze, @root_key, @client.object_id,
                       @identity.object_id, @native_bls.object_id, @verify_query_signatures]
    key = [IcAgent::Route.endpoint(id, :read_state), group]
    @flights.fetch(key, @query_budget) { super }
  end
end
