# frozen_string_literal: true

module IcAgent
  class QueryBatch
    Result = Data.define(:index, :value, :error)

    def initialize(agent, requests, concurrency, timeout, cancelled = nil, observer = nil)
      @observer = observer
      @queued_at = now if observer
      unless requests.is_a?(Array) && concurrency.is_a?(Integer) && concurrency.between?(1, 64)
        raise ArgumentError, 'Expected an array and concurrency between 1 and 64'
      end
      unless timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout >= 0
        raise ArgumentError, 'Invalid batch timeout'
      end

      @deadline = now + timeout
      @cancelled = cancelled
      @query_raw = agent.method(:query_raw)
      @keywords = query_keywords if @query_raw.owner != Agent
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

    # Older Agent subclasses accept only positional arguments. Sending keywords
    # to those methods can silently replace the optional return type with a Hash.
    def query_keywords
      params = @query_raw.parameters
      return %i[timeout cancelled] if params.any? { |kind, _| kind == :keyrest }

      params.filter_map { |kind, name| name if %i[key keyreq].include?(kind) }
    end

    def remaining_time
      raise TimeoutError, 'Batch query cancelled' if @cancelled&.call

      remaining = @deadline - now
      raise Timeout::Error unless remaining.positive?

      remaining
    end

    def query(index)
      Instrumentation.emit(@observer, :queue, @queued_at, true) if @observer
      remaining = remaining_time
      options = { timeout: remaining, cancelled: @cancelled }
      if @keywords
        # An override may do work outside super or implement its own transport.
        value = Timeout.timeout(remaining) { @query_raw.call(*@requests[index], **options.slice(*@keywords)) }
        remaining_time
      else
        value = @query_raw.call(*@requests[index], **options)
      end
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
