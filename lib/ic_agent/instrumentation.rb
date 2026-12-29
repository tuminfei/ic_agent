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
