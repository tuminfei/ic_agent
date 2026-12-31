# frozen_string_literal: true

# Synthetic ICRC-3 Candid workload. No chain, archive or settlement claims.
require File.join(Dir.pwd, 'spec/support/offline')
Offline.verify!
require 'ic_agent'
require 'json'

types = IcAgent::Interface.new('ICRC-3').signature('icrc3_get_blocks').last
rows = Array.new(500) do |i|
  fields = [['n', { 'Nat' => i }], ['memo', { 'Blob' => [i % 256] * 64 }]]
  { 'id' => i, 'block' => { 'Map' => fields } }
end
page = { 'log_length' => rows.length, 'blocks' => rows, 'archived_blocks' => [] }
wire = IcAgent::Candid.encode_bytes([{ type: types.first, value: page }])
run = lambda do
  actual = IcAgent::Candid.decode_bytes(wire, types, exact_arity: true)
  raise 'Block mismatch' unless actual.first.fetch('value') == page
end
run.call
GC.start
before = GC.stat
start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
10.times { run.call }
elapsed = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start
after = GC.stat
puts JSON.generate(version: IcAgent::VERSION, rows: rows.length, repeats: 10, bytes: wire.bytesize,
                   sha256: Digest::SHA256.hexdigest(wire), cpu: elapsed, gc: after[:count] - before[:count],
                   allocations: after[:total_allocated_objects] - before[:total_allocated_objects])
Offline.verify!
