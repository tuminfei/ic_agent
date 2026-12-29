# frozen_string_literal: true

# Test-only, synthetic query waves. Never handles a signed envelope.
require 'tmpdir'
require 'json'

def measure(kind, width)
  samples = []
  ports = []
  36.times do |index|
    before = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    connections = yield
    duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - before
    next if index < 4

    ports.concat(connections)
    samples << duration
  end
  puts JSON.generate(protocol: kind, width: width, connections: ports.uniq.size, seconds: samples)
end

def compare(origin, cert, width)
  pool = IcAgent::PersistentTransport.new(origin, size: width)
  h2 = HTTPX.with(ssl: { ca_file: cert, alpn_protocols: ['h2'] })
  httpx_pool = Array.new(width) { HTTPX.with(ssl: { ca_file: cert, alpn_protocols: ['http/1.1'] }).plugin(:persistent) }
  h2.wrap do |session|
    h1_wave = lambda do
      Array.new(width) do
        Thread.new do
          response = pool.request(:post, '/query', body: 'abc'.b)
          raise 'Wrong HTTP/1.1' unless response.headers['x-protocol'] == 'http/1.1' && response.body == 'ok'

          response.headers.fetch('x-connection')
        end
      end.map(&:value)
    end
    httpx_wave = lambda do
      httpx_pool.map do |connection|
        Thread.new do
          response = connection.post("#{origin}/query", body: 'abc'.b)
          response.raise_for_status
          raise 'Wrong HTTPX HTTP/1.1' unless response.headers['x-protocol'] == 'http/1.1' && response.to_s == 'ok'

          response.headers['x-connection']
        end
      end.map(&:value)
    end
    h2_wave = lambda do
      requests = Array.new(width) { [:post, "#{origin}/query", { body: 'abc'.b }] }
      session.request(requests).map do |response|
        response.raise_for_status
        raise 'Wrong HTTP/2' unless response.headers['x-protocol'] == 'h2' && response.to_s == 'ok'

        response.headers['x-connection']
      end
    end
    [[:http1, h1_wave], [:httpx1, httpx_wave], [:h2, h2_wave],
     [:h2, h2_wave], [:httpx1, httpx_wave], [:http1, h1_wave]].each do |name, wave|
      measure(name, width, &wave)
    end
  end
  %w[reset slow].each do |action|
    result = h2.with(timeout: { request_timeout: 0.1 }).get("#{origin}/#{action}")
    raise "No error on #{action}" unless result.is_a?(HTTPX::ErrorResponse)

    warn "#{action}: #{result.error.class}"
  end
ensure
  httpx_pool&.each(&:close)
  pool&.close
  h2&.close
end

Dir.mktmpdir do |dir|
  cert = File.join(dir, 'cert.pem')
  key = File.join(dir, 'key.pem')
  system('openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
         '-subj', '/CN=localhost', '-addext', 'subjectAltName=IP:127.0.0.1',
         '-keyout', key, '-out', cert, err: File::NULL, exception: true)
  ENV['SSL_CERT_FILE'] = cert
  require 'httpx'
  require_relative '../../lib/ic_agent/persistent_transport'
  IO.popen(['node', File.join(__dir__, 'server.cjs'), key, cert]) do |server|
    port = Integer(server.gets)
    [8, 16].each { |width| compare("https://127.0.0.1:#{port}", cert, width) }
  ensure
    Process.kill('TERM', server.pid)
  end
end
