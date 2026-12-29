# frozen_string_literal: true

# ICP-065 experiment only. Never loaded by the gem. A batch owns its flights;
# each query still decodes and verifies its own certificate and node signature.
module InflightExperiment
  class Flights
    def initialize
      @pending = {}
      @lock = Mutex.new
    end

    def fetch(key, budget)
      Thread.handle_interrupt(Exception => :never) do
        leader = false
        slot = @lock.synchronize do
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
                slot[:signal].wait(@lock, 0.02) unless slot[:done]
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

  def query_many(requests, **options)
    batch = clone(freeze: false)
    batch.instance_variable_set(:@flights, Flights.new)
    IcAgent::Agent.instance_method(:query_many).bind_call(batch, requests, **options)
  end

  def read_state_raw(id, paths, verify = true)
    return super unless @flights && !verify && paths == [['subnet']]

    key = [IcAgent::Route.endpoint(id, :read_state), @identity.sender.bytes.b.freeze, @root_key,
           @client.object_id, @identity.object_id, @native_bls.object_id, @verify_query_signatures]
    bytes = @flights.fetch(key, @query_budget) { IcAgent::CBOR.encode(super) }
    IcAgent::Certification.decode(bytes)
  end
end
