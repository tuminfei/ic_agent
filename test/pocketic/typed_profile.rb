# frozen_string_literal: true

require 'json'

# Run each mode in a fresh child of the PocketIC harness.
module TypedProfile
  def self.run(port, root, id)
    kind = ENV.fetch('IC_TYPED_PROFILE')
    url = "http://127.0.0.1:#{port}"
    transport = case kind
                when 'default' then IcAgent::HttpTransport.new(url)
                when 'pool' then IcAgent::PersistentTransport.new(url, size: 1)
                else raise 'Invalid transport'
                end
    backend = IcAgent::NativeBLS.new(ENV.fetch('IC_NATIVE_LIB'))
    identity = IcAgent::Identity.new(Digest::SHA256.hexdigest('local disposable counter ICP-072'))
    agent = IcAgent::Agent.new(identity, IcAgent::Client.new(transport: transport), nil, 240, root, native_bls: backend)
    return paired(agent, kind, id) if ENV['IC_TYPED_HEX'] == 'paired'

    legacy = ENV.fetch('IC_TYPED_HEX') == '1'
    agent.define_singleton_method(:query_raw) { |*a, **kw| super(*a, **kw) } if legacy
    actor = IcAgent::Actor.new(agent, id, File.read(File.join(__dir__, 'counter.did')))
    5.times { raise 'Warmup failed' unless actor.get == [0] }
    allocated = GC.stat(:total_allocated_objects)
    gc = GC.count
    cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
    times = Array.new(250) do
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      raise 'Incorrect signed reply' unless actor.get == [0]

      Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    end
    puts JSON.generate(transport: kind, hex: legacy, seconds: times,
                       cpu: Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu,
                       gc: GC.count - gc, allocations: GC.stat(:total_allocated_objects) - allocated,
                       rss_kib: Integer(IO.popen(['ps', '-o', 'rss=', '-p', Process.pid.to_s], &:read)))
  ensure
    transport.close if transport.respond_to?(:close)
  end

  def self.paired(agent, kind, id)
    legacy = agent.clone
    legacy.define_singleton_method(:query_raw) { |*a, **kw| super(*a, **kw) }
    did = File.read(File.join(__dir__, 'counter.did'))
    actors = [legacy, agent].map { |reader| IcAgent::Actor.new(reader, id, did) }
    times = [[], []]
    510.times do |i|
      [i % 2, 1 - i % 2].each do |index|
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise 'Incorrect signed reply' unless actors[index].get == [0]

        times[index] << Process.clock_gettime(Process::CLOCK_MONOTONIC) - start if i >= 10
      end
    end
    puts JSON.generate(transport: kind, hex: times.first, binary: times.last)
  end
end
