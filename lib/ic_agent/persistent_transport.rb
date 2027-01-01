# frozen_string_literal: true

require 'net/http'
require 'zlib'
require_relative 'http_transport'
require_relative 'instrumentation'

module IcAgent
  # Opt-in pool for a single origin. Each slot is owned by one request at a time.
  class PersistentTransport
    def initialize(url, size: 4, open_timeout: 30, read_timeout: 120, observer: nil, max_response_bytes: nil)
      @limit = HttpTransport::Body.validate(max_response_bytes)
      @observer = observer
      @origin = URI.parse(url)
      unless @origin.is_a?(URI::HTTP) && @origin.host && ['', '/'].include?(@origin.path) &&
             !@origin.userinfo && !@origin.query && !@origin.fragment
        raise ArgumentError, 'Expected an HTTP(S) origin'
      end
      raise ArgumentError, 'Invalid pool size' unless size.is_a?(Integer) && size.between?(1, 64)

      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @slots = Queue.new
      size.times { @slots << [] }
    end

    def request(method, path, body: nil, read_timeout: @read_timeout, &before_send)
      read_timeout = [read_timeout, @read_timeout].compact.min if method == :post
      message = { get: Net::HTTP::Get, post: Net::HTTP::Post }.fetch(method).new(path, HttpTransport::HEADERS)
      message.body = body&.b
      # Keep ownership visible to ensure even when a deadline interrupts the observer.
      slot = nil
      Instrumentation.measure(@observer, :pool_wait) { slot = checkout(&before_send) }
      raise TransportError, 'Pool closed' unless slot

      http = slot.pop
      Instrumentation.measure(@observer, :connect) { http = connect } unless http
      http.read_timeout = read_timeout
      http.write_timeout = read_timeout
      before_send&.call
      if @limit
        buffer = HttpTransport::Body.new(@limit)
        result = http.request(message) { |res| res.read_body { |chunk| buffer.append(chunk) } }
        bytes = buffer.bytes
      else
        result = http.request(message)
        bytes = result.body.to_s.b
      end
      response = HttpTransport::Response.new(result.code.to_i, result.each_header.to_h, bytes)
      slot << http
      response
    rescue Timeout::Error => e
      raise TimeoutError.new('HTTP request timed out', cause_class: e.class), cause: nil
    rescue IOError, SystemCallError, SocketError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse,
           Net::HTTPHeaderSyntaxError, Net::ProtocolError, Zlib::Error => e
      raise TransportError.new('HTTP request failed', cause_class: e.class), cause: nil
    ensure
      if slot
        finish(http) if slot.empty?
        release(slot)
      end
    end

    def close
      @slots.close
      while (slot = @slots.pop)
        finish(slot.pop)
      end
    end

    private

    def checkout
      return @slots.pop unless block_given?

      loop do
        yield
        slot = @slots.pop(timeout: 0.05)
        return slot if slot || @slots.closed?
      end
    end

    def connect
      http = Net::HTTP.new(@origin.hostname, @origin.port)
      http.use_ssl = @origin.scheme == 'https'
      http.open_timeout = @open_timeout
      http.max_retries = 0
      http.start
    end

    def release(slot)
      @slots << slot
    rescue ClosedQueueError
      finish(slot.pop)
    end

    def finish(http)
      http.finish if http&.started?
    rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
      # A broken socket is already discarded, preserve the original outcome.
      nil
    end
  end
end
