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
    private_constant :PHASES

    def initialize
      @lock = Mutex.new
      @stats = {}
    end

    def call(event)
      phase, seconds, completed = event.values_at(:phase, :seconds, :completed)
      return unless phase.is_a?(Symbol) && PHASES.include?(phase)
      return unless seconds.is_a?(Float) && seconds.finite? && seconds >= 0
      return unless completed.equal?(true) || completed.equal?(false)

      @lock.synchronize do
        row = @stats[phase] ||= { count: 0, failed: 0, seconds: 0.0, maximum: 0.0 }
        row[:count] += 1
        row[:failed] += 1 unless completed
        row[:seconds] += seconds
        row[:maximum] = seconds if seconds > row[:maximum]
      end
      nil
    end

    def snapshot
      @lock.synchronize { @stats.transform_values { |row| row.dup.freeze }.freeze }
    end
  end
end
