# frozen_string_literal: true

# CPU-only comparison. Run each mode in a separate process under time -l.
require 'ic_agent'
require 'json'

mode = ARGV.fetch(0)
pool = IcAgent::QueryPool.new(concurrency: 4)
opts = IcAgent::CallOptions.new
payload = 'x'.b * (1 << 20)
args = [{ type: IcAgent::Candid::BaseTypes.blob, value: payload }]
codec = IcAgent.const_get(:TypedCall)
raise unless codec.encode([]) == IcAgent::Candid.encode_bytes([])

task, count = case mode
              when 'empty' then [-> { IcAgent::Candid.encode_bytes([]) }, 50_000]
              when 'constant' then [-> { codec.encode([]) }, 50_000]
              when 'threads' then [-> { Array.new(4) { Thread.new { 1 } }.map(&:value) }, 500]
              when 'pool' then [-> { Array.new(4) { pool.send(:schedule, opts) { 1 } }.map(&:value) }, 500]
              when 'repeated' then [-> { IcAgent::Candid.encode_bytes([{ type: args.first[:type], value: 'x'.b }]) }, 50_000]
              when 'blob' then [-> { IcAgent::Candid.encode_bytes(args) }, 100]
              when 'hex' then [-> { [IcAgent::Candid.encode(args)].pack('H*') }, 100]
              else raise ArgumentError
              end
4.times { task.call }
GC.start
before = GC.stat
cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
samples = Array.new(count) do
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  task.call
  Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
end
cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
after = GC.stat
raise unless pool.close

puts JSON.generate(mode: mode, samples: samples, cpu: cpu, gc: after[:count] - before[:count],
                   allocations: after[:total_allocated_objects] - before[:total_allocated_objects])
