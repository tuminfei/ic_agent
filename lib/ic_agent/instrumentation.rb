# frozen_string_literal: true

module IcAgent
  module Instrumentation
    module_function

    def measure(observer, phase)
      return yield unless observer

      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = yield
      completed = true
      result
    ensure
      emit(observer, phase, start, !!completed) if start
    end

    def emit(observer, phase, start, completed)
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
      if observer.instance_of?(Metrics)
        observer.send(:record, phase, elapsed, completed)
        return
      end

      observer.call({ phase: phase, seconds: elapsed, completed: completed }.freeze)
    rescue StandardError
      # An observer must never change a submission outcome or trigger a retry.
      nil
    end
  end
end

module IcAgent
  # Bounded counters. Never retain event hashes or user-supplied labels.
  class Metrics
    PHASES = %i[auth_read connect decode encode http pool_wait queue retry submit verify_query verify_state sign].freeze
    SLOTS = PHASES.each_with_index.to_h.freeze
    private_constant :PHASES, :SLOTS

    def initialize
      @lock = Mutex.new
      @stats = Array.new(PHASES.size) { [0, 0, 0.0, 0.0] }
    end

    def call(event)
      phase, seconds, completed = event.values_at(:phase, :seconds, :completed)
      return unless phase.is_a?(Symbol) && PHASES.include?(phase)
      return unless seconds.is_a?(Float) && seconds.finite? && seconds >= 0
      return unless completed.equal?(true) || completed.equal?(false)

      record(phase, seconds, completed)
    end

    def snapshot
      @lock.synchronize do
        SLOTS.each_with_object({}) do |(phase, slot), out|
          count, failed, seconds, maximum = @stats[slot]
          next if count.zero?

          out[phase] = { count: count, failed: failed, seconds: seconds, maximum: maximum }.freeze
        end.freeze
      end
    end

    private

    # Only SDK-generated events can bypass the public event validator.
    def record(phase, seconds, completed)
      slot = SLOTS[phase]
      return unless slot

      @lock.synchronize do
        row = @stats[slot]
        row[0] += 1
        row[1] += 1 unless completed
        row[2] += seconds
        row[3] = seconds if seconds > row[3]
      end
      nil
    end
  end
end
