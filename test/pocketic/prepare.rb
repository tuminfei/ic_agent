# frozen_string_literal: true

require 'ic_agent'
require 'json'

# Isolate parameter preparation, including hex conversion on the legacy path.
[0, 1024, 65_536, 1 << 20].each do |size|
  args = size.zero? ? [] : [{ type: IcAgent::Candid::BaseTypes.text, value: 'x' * size }]
  legacy = -> { [IcAgent::Candid.encode(args)].pack('H*') }
  binary = -> { IcAgent::Candid.encode_bytes(args) }
  abort 'Parameter mismatch' unless legacy.call == binary.call

  samples = [[], []]
  104.times do |i|
    [i % 2, 1 - i % 2].each do |j|
      operation = [legacy, binary][j]
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      operation.call
      samples[j] << Process.clock_gettime(Process::CLOCK_MONOTONIC) - start if i >= 4
    end
  end
  puts JSON.generate(size: size, hex: samples.first, binary: samples.last)
end
