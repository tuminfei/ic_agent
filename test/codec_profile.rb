# frozen_string_literal: true

require File.join(Dir.pwd, 'spec/support/offline')
Offline.verify!
require 'ic_agent'
require 'json'

def measure(name, n)
  3.times { yield }
  GC.start
  allocated = GC.stat(:total_allocated_objects)
  start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
  n.times { yield }
  cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start
  count = GC.stat(:total_allocated_objects) - allocated
  puts JSON.generate(version: IcAgent::VERSION, name: name, n: n, allocations: count, cpu: cpu)
end

c = IcAgent::Candid
t = c::BaseTypes
type = t.record('id' => t.nat, 'result' => t.variant('ok' => t.opt(t.text), 'err' => t.nat))
value = { 'id' => 1, 'result' => { 'ok' => ['ok'] } }
wire = c.encode_bytes([{ type: type, value: value }])
measure('record_variant', 3000) { raise unless c.decode_bytes(wire, [type]).first['value'] == value }
measure('wire_schema', 3000) { c.decode_bytes(wire) }
fields = Array.new(16) { |i| { type: t.nat64, value: i } }
measure('multi', 1000) { c.encode_bytes(fields) }
[64 << 10, 1 << 20, 4 << 20, 16 << 20].each do |size|
  blob = t.blob
  # The input cap includes the Candid envelope. Leave room at the boundary.
  payload = 'x'.b * [size, (16 << 20) - 16].min
  bytes = c.encode_bytes([{ type: blob, value: payload }])
  measure("blob-#{size}", 30) { raise unless c.decode_bytes(bytes, [blob]).first['value'] == payload }
end
Offline.verify!
