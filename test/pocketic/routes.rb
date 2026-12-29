# frozen_string_literal: true

require 'ic_agent'
require 'socket'
require 'json'

# Only the factory knows the loopback URLs. No DNS or external probes.
def profile(delays, strategy)
  servers = delays.map { TCPServer.new('127.0.0.1', 0) }
  threads = servers.each_with_index.map do |server, index|
    Thread.new do
      loop do
        socket = server.accept
        begin
          raise 'Wrong route' unless socket.gets.start_with?('GET /api/v2/status ')

          while (line = socket.gets)
            break if line == "\r\n"
          end
          sleep delays[index]
          socket.write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
        ensure
          socket.close
        end
      end
    rescue IOError
      raise unless server.closed?
    end
  end
  origins = %w[https://a.example https://b.example]
  provider = IcAgent::RouteProvider.new(origins, strategy: strategy) do |origin|
    port = servers.fetch(origins.index(origin)).addr[1]
    IcAgent::PersistentTransport.new("http://127.0.0.1:#{port}", size: 1)
  end
  client = IcAgent::Client.new(transport: provider)
  times = Array.new(200) do
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    raise 'Wrong response' unless client.status == 'ok'

    (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
  end
  puts JSON.generate(delays: delays, strategy: strategy, p95_ms: times.sort[189], samples_ms: times)
ensure
  provider&.close
  servers.each(&:close)
  threads.each(&:value)
end

[[0.005, 0.025], [0.01, 0.01]].each do |delays|
  %i[round_robin latency latency round_robin].each { |strategy| profile(delays, strategy) }
end
