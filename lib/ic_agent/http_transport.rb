# frozen_string_literal: true

require 'faraday'
require 'timeout'
require_relative 'errors'

module IcAgent
  class HttpTransport
    Response = Data.define(:status, :headers, :body)
    HEADERS = { 'Content-Type' => 'application/cbor' }.freeze

    def initialize(url, open_timeout: 30, read_timeout: 120, connection: nil)
      @connection = connection || Faraday.new(url: url) { |builder| builder.adapter :net_http }
      @open_timeout = open_timeout
      @read_timeout = read_timeout
    end

    # One attempt. Only the protocol caller knows whether a POST is safe to retry.
    def request(method, path, body: nil, read_timeout: @read_timeout)
      read_timeout = [read_timeout, @read_timeout].compact.min if method == :post
      result = @connection.run_request(method, path, body&.b, HEADERS) do |req|
        req.options.open_timeout = @open_timeout
        req.options.read_timeout = read_timeout
      end
      Response.new(result.status, result.headers.to_h, result.body.to_s.b)
    rescue Faraday::TimeoutError, Timeout::Error => e
      raise TimeoutError.new('HTTP request timed out', cause_class: e.class), cause: nil
    rescue Faraday::Error, IOError, SystemCallError, SocketError => e
      raise TransportError.new('HTTP request failed', cause_class: e.class), cause: nil
    end
  end
end
