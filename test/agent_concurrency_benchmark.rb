# frozen_string_literal: true

require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'

# Synthetic latency only. No transport, certificates or Candid decoding.
class DelayedReader < IcAgent::Agent
  attr_reader :times

  def initialize
    super(nil, nil)
    @times = Queue.new
  end

  def query_raw(_target, _method, arg)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    sleep 0.02
    @times << Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    arg
  end
end

reader = DelayedReader.new
requests = Array.new(32) { |i| ['aaaaa-aa', 'get', i.to_s] }
[1, 4, 8, 16].each do |limit|
  times = []
  elapsed = Array.new(6) do |round|
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    results = reader.query_many(requests, concurrency: limit)
    duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    abort 'Invalid batch' unless results.all? { |r| r.error.nil? && r.value == r.index.to_s }
    samples = Array.new(requests.size) { reader.times.pop(true) }
    times.concat(samples) unless round.zero?
    duration
  end
  median = elapsed.drop(1).sort[2]
  times.sort!
  puts format('workers=%d batch_ms=%.2f qps=%.2f service_p95_ms=%.2f service_p99_ms=%.2f',
              limit, median * 1000, requests.size / median,
              times[(times.length * 0.95).ceil - 1] * 1000, times[(times.length * 0.99).ceil - 1] * 1000)
end
Offline.verify!
