# frozen_string_literal: true

require_relative 'instrumentation'
require_relative 'route_provider'
require_relative 'route'

module IcAgent
  class Client
    DEFAULT_TIMEOUT = 120
    DEFAULT_TIMEOUT_QUERY = 30

    def initialize(url = 'https://ic0.app', open_timeout: DEFAULT_TIMEOUT_QUERY, read_timeout: DEFAULT_TIMEOUT,
                   read_retries: 0, transport: nil, observer: nil)
      @observer = observer
      raise ArgumentError, 'Expected 0..3 read retries' unless read_retries.is_a?(Integer) && read_retries.between?(0, 3)

      @transport = transport || HttpTransport.new(url, open_timeout: open_timeout, read_timeout: read_timeout)
      @read_timeout = read_timeout
      @read_retries = read_retries
    end

    def query(canister_id, data, budget: nil)
      read(:post, Route.endpoint(canister_id, :query), body: data, budget: budget)
    end

    def call(canister_id, req_id, data)
      submit(canister_id, req_id, data)
      req_id
    end

    def submit(canister_id, req_id, data)
      response = Instrumentation.measure(@observer, :submit) do
        @transport.request(:post, Route.endpoint(canister_id, :call), body: data)
      end
      unless response.status.between?(200, 299)
        raise UnknownOutcomeError.new("Update HTTP status #{response.status}", request_id: req_id)
      end

      response
    rescue TransportError => e
      raise UnknownOutcomeError.new('Update submission outcome unknown', request_id: req_id,
                                    cause_class: e.cause_class || e.class), cause: nil
    end

    def read_state(canister_id, data, budget: nil)
      read(:post, Route.endpoint(canister_id, :read_state), body: data, budget: budget)
    end

    def status(timeout: DEFAULT_TIMEOUT_QUERY)
      read(:get, '/api/v2/status', read_timeout: timeout)
    end

    private

    def read(method, path, budget: nil, **options)
      remaining = @read_retries
      loop do
        seconds = budget&.call
        options[:read_timeout] = [@read_timeout, seconds].compact.min if seconds && accepts_read_timeout?
        begin
          response = Instrumentation.measure(@observer, :http) { @transport.request(method, path, **options) }
        rescue TransportError => e
          raise unless remaining.positive? && (@transport.is_a?(RouteProvider) || e.is_a?(TimeoutError) || e.cause_class == Faraday::ConnectionFailed)

          backoff(remaining, budget)
          remaining -= 1
          next
        end
        return response.body if response.status.between?(200, 299)

        unless remaining.positive? && [429, 503].include?(response.status)
          raise ProtocolError, "Read HTTP status #{response.status}"
        end

        backoff(remaining, budget)
        remaining -= 1
      end
    end

    # A legacy transport may only accept body:. The Agent still enforces its total deadline.
    def accepts_read_timeout?
      @transport.method(:request).parameters.any? do |kind, name|
        kind == :keyrest || ([:key, :keyreq].include?(kind) && name == :read_timeout)
      end
    end

    def backoff(remaining, budget)
      delay = rand * 0.05 * (2**(@read_retries - remaining))
      seconds = budget&.call
      raise TimeoutError, 'No remaining retry budget' if seconds && delay >= seconds

      Instrumentation.measure(@observer, :retry) { sleep(delay) }
    end
  end
end
