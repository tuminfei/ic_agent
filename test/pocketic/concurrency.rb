# frozen_string_literal: true

# Only invoked from the counter harness with its local root and disposable identity.
module CounterConcurrency
  class MeteredTransport < IcAgent::PersistentTransport
    def initialize(url)
      super(url, size: 16)
      @calls = Queue.new
    end

    def request(...)
      @calls << Thread.current.object_id
      super
    end

    def counts
      calls = Array.new(@calls.size) { @calls.pop(true) }
      [calls.size, calls.uniq.size]
    end
  end

  class Reader < IcAgent::Agent
    attr_accessor :samples

    def query_raw(...)
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      super
    ensure
      samples << Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    end
  end

  def self.run(port, agent, id, args)
    pool = MeteredTransport.new("http://127.0.0.1:#{port}")
    reader = Reader.new(agent.identity, IcAgent::Client.new(transport: pool), nil, 240, agent.root_key)
    [1, 4, 8, 16].each do |limit|
      reader.samples = Queue.new
      count = 16
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      results = reader.query_many(Array.new(count) { [id, 'get', args] }, concurrency: limit)
      seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
      abort 'Unexpected query result' unless results.all? { |r| !r.error && r.value.first.fetch('value') == 1 }
      calls, workers = pool.counts
      abort 'Unexpected transport use' unless calls == 2 * count && workers <= limit

      times = Array.new(count) { reader.samples.pop(true) }.sort
      puts format('workers=%d HTTP=%d qps=%.2f p95=%.1fms p99=%.1fms',
                  limit, calls, count / seconds, times[(count * 0.95).ceil - 1] * 1000,
                  times[(count * 0.99).ceil - 1] * 1000)
    end
  ensure
    pool&.close
  end
end
