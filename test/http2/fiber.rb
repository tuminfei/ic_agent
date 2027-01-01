# frozen_string_literal: true

# Optional scheduler smoke test. No network and no runtime dependency.
require 'async'
require_relative '../../lib/ic_agent'
pool = IcAgent::QueryPool.new(concurrency: 2, capacity: 16)
begin
  Async do |parent|
    jobs = 12.times.map do |index|
      parent.async do
        handle = pool.send(:schedule, IcAgent::CallOptions.new(timeout: 2)) { index }
        handle.value(timeout: 2)
      end
    end
    raise unless jobs.map(&:wait) == (0...12).to_a
  end.wait
ensure
  raise unless pool.close
end
puts 'PASS Fiber scheduler with bounded workers'
