# frozen_string_literal: true

require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'
require 'json'

fixture = JSON.parse(File.read(File.expand_path('../test/interop/certificates.json', __dir__)))
key = [fixture.fetch('root')].pack('H*')
backend = IcAgent::NativeBLS.new(ENV.fetch('IC_NATIVE_LIB'))
[nil, backend].each do |native|
  verifier = IcAgent::Certification.new(key, native_bls: native, clock: -> { fixture.fetch('time_ns') })
  fixture.fetch('samples').each do |name, hex|
    cert = IcAgent::Certification.decode([hex].pack('H*'))
    begin
      verifier.verify!(cert, 'aaaaa-aa')
      abort "Accepted #{name}" unless name == 'fresh'
    rescue IcAgent::VerificationError
      raise if name == 'fresh'
    end
  end
  cert = IcAgent::Certification.decode([fixture.fetch('samples').fetch('fresh')].pack('H*'))
  samples = Array.new(5) do
    GC.start
    allocated = GC.stat(:total_allocated_objects)
    cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
    verifier.verify!(cert, 'aaaaa-aa')
    [Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu, GC.stat(:total_allocated_objects) - allocated]
  end
  puts JSON.generate(native: !!native, cpu_seconds_and_objects: samples)
end
Offline.verify!
