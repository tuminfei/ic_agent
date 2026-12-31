# frozen_string_literal: true

# A disposable signed query against a local stub. No replica or certificate.
require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'
require 'json'

body = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'status' => 'replied', 'reply' => { 'arg' => 'ok'.b } }))
response = IcAgent::HttpTransport::Response.new(200, {}, body)
transport = Object.new
transport.define_singleton_method(:request) { |*| response }
enabled = ARGV.fetch(0) == 'metrics'
observer = IcAgent::Metrics.new if enabled
client = IcAgent::Client.new(observer: observer, transport: transport)
agent = IcAgent::Agent.new(IcAgent::Identity.new, client, verify_query_signatures: false, observer: observer)
query = -> { raise unless agent.query_raw('aaaaa-aa', 'echo', '4449444c0000') == 'ok' }
100.times { query.call }
before = GC.stat
cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
times = Array.new(2000) do
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  query.call
  Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
end
cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
stats = GC.stat
puts JSON.generate(version: IcAgent::VERSION, metrics: enabled, seconds: times, cpu: cpu,
                   allocations: stats[:total_allocated_objects] - before[:total_allocated_objects],
                   gc: stats[:count] - before[:count], phases: observer&.snapshot)
Offline.verify!
