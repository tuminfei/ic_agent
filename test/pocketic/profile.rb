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
    if ENV['IC_PHASES'] == '1'
      events = Queue.new
      meter = ->(event) { events << event }
    end
    calls = Queue.new
    transport.define_singleton_method(:request) do |*a, **kw|
      calls << Thread.current.object_id
      IcAgent::Instrumentation.measure(meter, :transport) { super(*a, **kw) }
    end
    backend = IcAgent::NativeBLS.new(ENV.fetch('IC_NATIVE_LIB')) if ENV['IC_NATIVE_LIB']
    options = backend ? { native_bls: backend } : {}
    options[:observer] = meter if meter
    reader = IcAgent::Agent.new(agent.identity, IcAgent::Client.new(transport: transport), nil, 240, agent.root_key, **options)
    experiment = ENV['IC_INFLIGHT'] == '1'
    if experiment
      require_relative 'inflight'
      reader.extend(InflightExperiment)
    end
    if meter
      reader.define_singleton_method(:read_state_raw) do |*a|
        IcAgent::Instrumentation.measure(meter, :state_read) { super(*a) }
      end
      # Only the loopback child process loads this probe. Undo it in ensure.
      decoder = IcAgent::Certification.method(:decode)
      IcAgent::Certification.define_singleton_method(:decode) do |bytes|
        IcAgent::Instrumentation.measure(meter, :certificate_decode) { decoder.call(bytes) }
      end
    end
    if ENV['IC_OVERLAP'] == '1'
      raise 'Measure unshared reads only' if experiment

      windows = Queue.new
      reader.define_singleton_method(:query_endpoint) do |*args|
        super(*args).tap { @query_finished = CounterProfile.now }
      end
      reader.define_singleton_method(:read_state_endpoint) do |*args|
        start = CounterProfile.now
        super(*args).tap { windows << [@query_finished, start, CounterProfile.now] }
      end
    end
    count = Integer(ENV.fetch('IC_SAMPLES', '500'))
    raise 'Invalid sample count' unless count.between?(1, 10_000)

    workers = nil
    [1, 4, 8, 16].each do |width|
      if experiment && width > 1 && ENV['IC_REUSE_WORKERS'] == '1'
        require_relative 'wave_workers'
        workers = reader.wave_workers = WaveWorkers.new(width)
      end
      reader.query_raw(id, 'get', args)
      windows&.clear
      calls.clear
      events&.clear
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

      workers&.close
      workers = nil
      sorted = Array.new(count) { times.pop }.sort
      puts JSON.generate(version: IcAgent::VERSION, transport: kind, native: !!backend, workers: width, count: count,
                         experiment: experiment, allocations: GC.stat(:total_allocated_objects) - allocated,
                         qps: count / elapsed, cpu_s: cpu, gc: GC.count - gc, http: calls.size,
                         rss_kib: Integer(IO.popen(['ps', '-o', 'rss=', '-p', Process.pid.to_s], &:read)),
                         threads_after: Thread.list.size, seconds: sorted)
      if windows
        raise 'Missing windows' unless windows.size == count

        # Only overlapping reads within a wave can share an in-flight response.
        spans = Array.new(count) { windows.pop }
        leaders = spans.each_slice(width).sum do |wave|
          finish = 0
          wave.sort_by { |row| row[1] }.count do |_, start, stop|
            next false if start < finish

            finish = stop
            true
          end
        end
        puts "OVERLAP #{JSON.generate(transport: kind, width: width, leaders: leaders, spans: spans)}"
      end
      if events
        groups = Array.new(events.size) { events.pop }.group_by { |e| e[:phase] }
        stats = groups.transform_values { |rows| [rows.size, rows.sum { |e| e[:seconds] }] }
        puts "PHASES #{JSON.generate(transport: kind, width: width, queries: count, stats: stats)}"
      end
      $stdout.flush
      reader.singleton_class.remove_method(:query_raw)
    end
  ensure
    IcAgent::Certification.define_singleton_method(:decode, decoder) if decoder
    workers&.close
    transport.close if transport.respond_to?(:close)
  end
end
