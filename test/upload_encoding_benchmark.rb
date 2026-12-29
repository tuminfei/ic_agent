# frozen_string_literal: true

require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'
require 'json'

types = IcAgent::Candid::BaseTypes
[65_536, 1_048_576].each do |size|
  args = [{ type: types.record('data' => types.blob), value: { 'data' => '{'.b * size } }]
  expected = IcAgent::Candid.encode_bytes(args)
  samples = { hex: [], binary: [] }
  12.times do |round|
    samples.keys.rotate(round % 2).each do |format|
      GC.start
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      bytes = format == :hex ? [IcAgent::Candid.encode(args)].pack('H*') : IcAgent::Candid.encode_bytes(args)
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
      abort 'Candid input changed' unless bytes == expected

      samples[format] << elapsed unless round.zero?
    end
  end
  puts JSON.generate(samples.merge(size: size))
end
