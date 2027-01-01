# frozen_string_literal: true

# Isolated loopback only. A single response per socket, no external endpoints.
require 'ic_agent'
require 'socket'
require 'zlib'
require 'timeout'

def serve(headers, payload)
  server = TCPServer.new('127.0.0.1', 0)
  worker = Thread.new do
    socket = server.accept
    begin
      socket.gets("\r\n\r\n")
      socket.write("HTTP/1.1 200 OK\r\nConnection: close\r\n#{headers}\r\n\r\n".b + payload)
    ensure
      socket.close
    end
  end
  yield "http://127.0.0.1:#{server.addr[1]}"
  worker.value
ensure
  server&.close
  worker&.kill&.join
end

Timeout.timeout(20) do
  [IcAgent::HttpTransport, IcAgent::PersistentTransport].each do |klass|
    gzip = Zlib.gzip('a' * 4096)
    [["Content-Length: 4", "a\xffbc".b, true],
     ["Content-Length: 5", 'abcde', false],
     ["Transfer-Encoding: chunked", "2\r\nab\r\n3\r\ncde\r\n0\r\n\r\n", false],
     ["Content-Encoding: gzip\r\nContent-Length: #{gzip.bytesize}", gzip, false]].each do |headers, body, allowed|
      serve(headers, body) do |url|
        transport = klass.new(url, max_response_bytes: headers.include?('gzip') ? 128 : 4)
        begin
          response = transport.request(:get, '/')
          raise 'Unexpected HTTP payload' unless allowed && response.body == body
        rescue IcAgent::ResponseLimitError
          raise if allowed
        ensure
          transport.close if transport.respond_to?(:close)
        end
      end
    end
    puts "PASS #{klass} fixed, chunked and inflated limits"
  end
end
