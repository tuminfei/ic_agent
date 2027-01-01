# frozen_string_literal: true

# Run in fresh processes with -I pointing to each checkout. Synthetic DID.
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
require 'ic_agent'
elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
did = (' ' * 40_000) + 'service : { read : () -> (nat) query }'
actor = -> { IcAgent::Canister.new(nil, 'aaaaa-aa', did) }
actor.call
before = GC.stat
times = Array.new(100) do
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  actor.call
  Process.clock_gettime(Process::CLOCK_MONOTONIC) - t
end
puts JSON.generate(version: IcAgent::VERSION, ruby: RUBY_DESCRIPTION, startup: elapsed, seconds: times,
                   allocations: GC.stat(:total_allocated_objects) - before[:total_allocated_objects])
