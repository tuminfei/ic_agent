# frozen_string_literal: true

require 'ic_agent'
require 'json'

# Run each sample in a fresh process to measure peak RSS including the SDK.
text = ('x' * (1024 * 1024)).freeze
fields = [{ type: IcAgent::Candid::BaseTypes.text, value: text }]
roundtrip = lambda do
  bytes = IcAgent::Candid.encode_bytes(fields)
  raise 'Invalid wire size' unless bytes.bytesize == text.bytesize + 10
  raise 'Invalid round trip' unless IcAgent::Candid.decode_bytes(bytes).first.fetch('value') == text
end
5.times { roundtrip.call }
GC.start
iterations = 25
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
iterations.times { roundtrip.call }
elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
puts JSON.generate(version: IcAgent::VERSION, ops_per_second: iterations / elapsed, bytes: text.bytesize)
