# frozen_string_literal: true

require 'ic_agent'
require 'json'
payload = 'x'.b * (1 << 20)
params = [{ type: IcAgent::Candid::BaseTypes.blob, value: payload }]
File.open(File::NULL, 'wb') do |io|
  op = case ARGV.fetch(0)
       when 'buffer' then -> { io.write(IcAgent::Candid.encode_bytes(params)) }
       when 'stream' then -> { IcAgent::Candid.write_blob(io, payload) }
       else raise ArgumentError
       end
  GC.start
  start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
  stats = GC.stat
  100.times { raise unless op.call == payload.bytesize + 12 }
  puts JSON.generate(mode: ARGV.first, count: 100, bytes: payload.bytesize,
                     cpu: Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start,
                     gc: GC.count - stats[:count], allocations: GC.stat(:total_allocated_objects) - stats[:total_allocated_objects])
end
