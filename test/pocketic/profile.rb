# frozen_string_literal: true

require 'json'

module CounterProfile
  def self.now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def self.run(port, agent, id, args)
    url = "http://127.0.0.1:#{port}"
    kind = ENV.fetch('IC_PROFILE')
    transport = case kind
                when 'default' then IcAgent::HttpTransport.new(url)
                when 'pool' then IcAgent::PersistentTransport.new(url, size: 16)
                else raise 'Expected default or pool'
                end
    calls = Queue.new
    transport.define_singleton_method(:request) do |*a, **kw|
      calls << Thread.current.object_id
      super(*a, **kw)
    end
    backend = IcAgent::NativeBLS.new(ENV.fetch('IC_NATIVE_LIB')) if ENV['IC_NATIVE_LIB']
    options = backend ? { native_bls: backend } : {}
    reader = IcAgent::Agent.new(agent.identity, IcAgent::Client.new(transport: transport), nil, 240, agent.root_key, **options)
    experiment = ENV['IC_INFLIGHT'] == '1'
    if experiment
      require_relative 'inflight'
      reader.extend(InflightExperiment)
    end
    count = Integer(ENV.fetch('IC_SAMPLES', '500'))
    raise 'Invalid sample count' unless count.between?(1, 10_000)

    [1, 4, 8, 16].each do |width|
      reader.query_raw(id, 'get', args)
      calls.clear
      times = Queue.new
      started = nil
      reader.define_singleton_method(:query_raw) do |*a, **kw|
        super(*a, **kw)
      ensure
        times << CounterProfile.now - started
      end
      cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      allocated = GC.stat(:total_allocated_objects)
      gc = GC.count
      before = now
      # One wave at a time, including worker creation and enqueue latency.
      count.times.each_slice(width) do |wave|
        started = now
        results = reader.query_many(Array.new(wave.size) { [id, 'get', args] }, concurrency: width)
        results.each do |result|
          abort "Signed read failed at width #{width}: #{result.error.class}" if result.error
          abort 'Unexpected counter' unless result.value.first.fetch('value') == 1
        end
      end
      elapsed = now - before
      cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
      minimum = experiment ? count + (count.to_f / width).ceil : count * 2
      abort 'Unexpected HTTP count' unless calls.size.between?(minimum, count * 2) && times.size == count

      sorted = Array.new(count) { times.pop }.sort
      puts JSON.generate(version: IcAgent::VERSION, transport: kind, native: !!backend, workers: width, count: count,
                         experiment: experiment, allocations: GC.stat(:total_allocated_objects) - allocated,
                         qps: count / elapsed, cpu_s: cpu, gc: GC.count - gc, http: calls.size,
                         rss_kib: Integer(IO.popen(['ps', '-o', 'rss=', '-p', Process.pid.to_s], &:read)),
                         threads_after: Thread.list.size, seconds: sorted)
      $stdout.flush
      reader.singleton_class.remove_method(:query_raw)
    end
  ensure
    transport.close if transport.respond_to?(:close)
  end
end
