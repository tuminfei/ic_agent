# frozen_string_literal: true

module IcAgent
  class QueryBatch
    Result = Data.define(:index, :value, :error)

    def initialize(agent, requests, concurrency, timeout, cancelled = nil)
      unless requests.is_a?(Array) && concurrency.is_a?(Integer) && concurrency.between?(1, 64)
        raise ArgumentError, 'Expected an array and concurrency between 1 and 64'
      end
      unless timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout >= 0
        raise ArgumentError, 'Invalid batch timeout'
      end

      @deadline = now + timeout
      @cancelled = cancelled
      @agent = agent
      @requests = requests.map do |args|
        raise ArgumentError, 'Expected query_raw arguments' unless args.is_a?(Array) && args.size.between?(3, 5)

        args.map { |v| v.is_a?(String) || v.is_a?(Array) ? v.dup.freeze : v }
      end
      @results = Array.new(requests.size)
      @size = [requests.size, concurrency].min
      @lock = Mutex.new
      @next = 0
    end

    def run
      workers = []
      @size.times { workers << Thread.new { consume } }
      workers.each(&:value)
      @results
    ensure
      workers.each(&:join)
    end

    private

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def consume
      loop do
        index = @lock.synchronize { @next += 1 } - 1
        break if index >= @requests.length

        @results[index] = query(index)
      end
    end

    def query(index)
      remaining = @deadline - now
      raise Timeout::Error unless remaining.positive?

      value = @agent.query_raw(*@requests[index], timeout: remaining, cancelled: @cancelled)
      Result.new(index, value, nil)
    rescue Timeout::Error
      Result.new(index, nil, TimeoutError.new('Batch deadline reached'))
    rescue Error, ArgumentError => e
      Result.new(index, nil, e)
    rescue StandardError => e
      Result.new(index, nil, AgentError.new('Query failed', cause_class: e.class))
    end
  end
end
