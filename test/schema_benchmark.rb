# frozen_string_literal: true

require 'ic_agent'
require 'json'

did = 'service : { read: (record { key: text; n: opt nat }) -> (vec nat8) query }'
interface = IcAgent::Interface.new('ICRC-1')
t = IcAgent::Candid::BaseTypes
type = t.record('key' => t.text, 'n' => t.opt(t.nat))
args = [{ type: type, value: { 'key' => 'ruby', 'n' => [42] } }]
{
  actor: -> { IcAgent::Canister.new(nil, 'aaaaa-aa', did) },
  signature: -> { interface.signature('icrc1_transfer') },
  codec: -> { IcAgent::Candid.decode_bytes(IcAgent::Candid.encode_bytes(args), [type]) }
}.each do |name, op|
  20.times { op.call }
  GC.start
  before = GC.stat
  start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
  2000.times { op.call }
  elapsed = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start
  puts JSON.generate(name: name, n: 2000, cpu: elapsed, gc: GC.count - before[:count],
                     allocations: GC.stat(:total_allocated_objects) - before[:total_allocated_objects])
end
