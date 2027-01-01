# frozen_string_literal: true

require 'faraday'
require 'timeout'
require_relative 'errors'

module IcAgent
  class ResponseLimitError < TransportError; end

  class HttpTransport
    class Body
      def self.validate(limit)
        raise ArgumentError, 'Invalid response limit' unless limit.nil? || (limit.is_a?(Integer) && limit.positive?)

        limit
      end

      attr_reader :bytes

      def initialize(limit)
        @limit = limit
        @bytes = String.new(encoding: Encoding::BINARY)
      end

      def append(chunk)
        raise ResponseLimitError, 'HTTP response exceeds byte limit' if chunk.bytesize > @limit - @bytes.bytesize

        @bytes << chunk.b
      end
    end

    Response = Data.define(:status, :headers, :body)
    HEADERS = { 'Content-Type' => 'application/cbor' }.freeze

    def initialize(url, open_timeout: 30, read_timeout: 120, connection: nil, max_response_bytes: nil)
      @limit = Body.validate(max_response_bytes)
      @connection = connection || Faraday.new(url: url) { |builder| builder.adapter :net_http }
      @open_timeout = open_timeout
      @read_timeout = read_timeout
    end

    # One attempt. Only the protocol caller knows whether a POST is safe to retry.
    def request(method, path, body: nil, read_timeout: @read_timeout)
      read_timeout = [read_timeout, @read_timeout].compact.min if method == :post
      buffer = Body.new(@limit) if @limit
      result = @connection.run_request(method, path, body&.b, HEADERS) do |req|
        req.options.on_data = proc { |chunk, *_| buffer.append(chunk) } if buffer
        req.options.open_timeout = @open_timeout
        req.options.read_timeout = read_timeout
      end
      # Non-streaming injected adapters may return the body directly.
      buffer.append(result.body.to_s) if buffer && buffer.bytes.empty?
      Response.new(result.status, result.headers.to_h, buffer ? buffer.bytes : result.body.to_s.b)
    rescue Faraday::TimeoutError, Timeout::Error => e
      raise TimeoutError.new('HTTP request timed out', cause_class: e.class), cause: nil
    rescue Faraday::Error, IOError, SystemCallError, SocketError => e
      raise TransportError.new('HTTP request failed', cause_class: e.class), cause: nil
    end
  end
end
