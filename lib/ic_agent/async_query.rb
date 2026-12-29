# frozen_string_literal: true

module IcAgent
  class QueryPool
    class Handle
      def initialize(options, &operation)
        @deadline = now + options.timeout
        @operation = operation
        @cancelled = options.cancelled
        @lock = Mutex.new
        @signal = ConditionVariable.new
      end

      def cancel
        finish(nil, TimeoutError.new('Query cancelled'))
      end

      def value(timeout: nil)
        limit = now + CallOptions.new(timeout: timeout).timeout unless timeout.nil?
        @lock.synchronize do
          until @done
            left = (limit ? [limit, @deadline].min : @deadline) - now
            raise TimeoutError, 'Query wait timed out' unless left.positive?

            @signal.wait(@lock, left)
          end
          raise @error if @error

          @value
        end
      end

      def inspect
        '#<IcAgent::QueryPool::Handle>'
      end

      protected

      def run
        stop = method(:stopped?).to_proc
        return cancel if stop.call

        remaining = @deadline - now
        raise TimeoutError, 'Query expired in queue' unless remaining.positive?

        result = @operation.call(remaining, stop)
        raise TimeoutError, 'Query deadline reached' if now >= @deadline

        finish(result, nil)
      rescue Error, ArgumentError => e
        finish(nil, e)
      rescue StandardError => e
        finish(nil, AgentError.new('Async query failed', cause_class: e.class))
      ensure
        @operation = @cancelled = nil
      end

      private

      def stopped?
        @lock.synchronize { @done } || @cancelled&.call
      rescue StandardError => e
        raise AgentError.new('Query cancellation check failed', cause_class: e.class), cause: nil
      end

      def finish(value, error)
        @lock.synchronize do
          return false if @done

          @value = value
          @error = error
          @done = true
          @signal.broadcast
          true
        end
      end

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end

    def initialize(concurrency: 4, capacity: 64)
      unless concurrency.is_a?(Integer) && concurrency.between?(1, 64) && capacity.is_a?(Integer) && capacity.positive?
        raise ArgumentError, 'Invalid query pool limits'
      end

      @queue = SizedQueue.new(capacity)
      @lock = Mutex.new
      @active = {}
      @workers = []
      concurrency.times { @workers << Thread.new { work } }
    rescue ThreadError
      @queue.close
      @workers.each(&:join)
      raise
    end

    # Cancellation is cooperative. A false return means an underlying call is still exiting.
    def close(timeout: 5)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + CallOptions.new(timeout: timeout).timeout
      @lock.synchronize do
        @queue.close
        while (queued = @queue.pop)
          queued.cancel
        end
        @active.each_key(&:cancel)
      end
      @workers.all? do |worker|
        worker != Thread.current && worker.join([deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max)
      end
    end

    def inspect
      '#<IcAgent::QueryPool>'
    end

    private

    def schedule(options, &operation)
      handle = Handle.new(options, &operation)
      @queue.push(handle, true)
      handle
    rescue ClosedQueueError
      raise AgentError, 'Query pool closed'
    rescue ThreadError
      raise AgentError, 'Query queue full'
    end

    def work
      while (handle = @queue.pop)
        begin
          @lock.synchronize { @queue.closed? ? handle.cancel : @active[handle] = true }
          handle.send(:run)
        ensure
          @lock.synchronize { @active.delete(handle) }
        end
      end
    end
  end

  class Agent
    def schedule_candid(pool, options, target, name, route, args, returns)
      raise ArgumentError, 'Expected QueryPool' unless pool.is_a?(QueryPool)

      reader = operation_copy
      deadline = monotonic + options.timeout
      id = snapshot_target(target)
      effective = snapshot_target(route)
      bytes = Instrumentation.measure(@observer, :encode) { TypedCall.encode(args).freeze }
      reader.enqueue_candid(pool, options, deadline, id, name, effective, bytes, returns)
    end

    # Called on the operation snapshot with immutable targets and encoded bytes.
    def enqueue_candid(pool, options, deadline, id, name, effective, bytes, returns)
      left = deadline - monotonic
      raise TimeoutError, 'Query expired before queueing' unless left.positive?
      budget = CallOptions.new(timeout: left, cancelled: options.cancelled)
      observer = @observer
      queued = monotonic if observer
      pool.send(:schedule, budget) do |_remaining, stop|
        Instrumentation.emit(observer, :queue, queued, true) if queued
        remaining = deadline - monotonic
        raise TimeoutError, 'Query expired in queue' unless remaining.positive?

        result = invoke_candid(:query_raw, id, name, bytes, returns, effective,
                               timeout: remaining, cancelled: stop)
        result.is_a?(Array) ? result.map { |item| item.fetch('value') } : result
      end
    end
    protected :schedule_candid, :enqueue_candid

    def query_async(canister_id, method_name, arg, return_type = nil, effective_canister_id = nil,
                    pool:, options: CallOptions.new)
      raise ArgumentError, 'Expected QueryPool and CallOptions' unless pool.is_a?(QueryPool) && options.is_a?(CallOptions)

      reader = operation_copy
      target = snapshot_target(canister_id)
      route = snapshot_target(effective_canister_id)
      method = method_name.dup.freeze
      hex = arg.dup.freeze
      returns = return_type.is_a?(Array) ? return_type.dup.freeze : return_type
      observer = @observer
      queued = monotonic if observer
      pool.send(:schedule, options) do |remaining, stop|
        if queued
          Instrumentation.emit(observer, :queue, queued, true)
          remaining = options.timeout - (monotonic - queued)
          raise TimeoutError, 'Query expired in queue' unless remaining.positive?
        end
        reader.query_raw(target, method, hex, returns, route, timeout: remaining, cancelled: stop)
      end
    end
  end
end
