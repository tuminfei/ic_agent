# frozen_string_literal: true

require_relative 'instrumentation'
require_relative 'route_provider'
require_relative 'route'

module IcAgent
  class Client
    DEFAULT_TIMEOUT = 120
    DEFAULT_TIMEOUT_QUERY = 30

    def initialize(url = 'https://ic0.app', open_timeout: DEFAULT_TIMEOUT_QUERY, read_timeout: DEFAULT_TIMEOUT,
                   read_retries: 0, transport: nil, observer: nil, max_response_bytes: nil)
      raise ArgumentError, 'Configure the custom transport directly' if transport && !max_response_bytes.nil?

      @observer = observer
      raise ArgumentError, 'Expected 0..3 read retries' unless read_retries.is_a?(Integer) && read_retries.between?(0, 3)

      @transport = transport || HttpTransport.new(url, open_timeout: open_timeout, read_timeout: read_timeout, max_response_bytes: max_response_bytes)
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

    def submit(canister_id, req_id, data, &before_send)
      before_send = pool_guard(before_send)
      response = Instrumentation.measure(@observer, :submit) do
        @transport.request(:post, Route.endpoint(canister_id, :call), body: data, &before_send)
      end
      unless response.status.between?(200, 299)
        raise UnknownOutcomeError.new("Update HTTP status #{response.status}", request_id: req_id,
                                        http_status: response.status, phase: :submit)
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

    # Custom adapters may yield a response after dispatch. Only the built-in
    # pools interpret a block as a pre-send check.
    def pool_guard(callback)
      return unless callback
      return unless @transport.is_a?(PersistentTransport) || @transport.is_a?(RouteProvider)

      callback if [PersistentTransport, RouteProvider].include?(@transport.method(:request).owner)
    end

    def read(method, path, budget: nil, **options)
      remaining = @read_retries
      # A pooled read can spend its budget waiting for a slot, before HTTP.
      before_send = pool_guard(budget)
      loop do
        seconds = budget&.call
        options[:read_timeout] = [@read_timeout, seconds].compact.min if seconds && accepts_read_timeout?
        begin
          response = if @observer
            Instrumentation.measure(@observer, :http) { @transport.request(method, path, **options, &before_send) }
          else
            @transport.request(method, path, **options, &before_send)
          end
        rescue TransportError => e
          raise if e.is_a?(ResponseLimitError)
          raise unless remaining.positive? && (@transport.is_a?(RouteProvider) || e.is_a?(TimeoutError) || e.cause_class == Faraday::ConnectionFailed)

          backoff(remaining, budget)
          remaining -= 1
          next
        end
        return response.body if response.status.between?(200, 299)

        unless remaining.positive? && [429, 503].include?(response.status)
          raise ProtocolError.new("Read HTTP status #{response.status}", http_status: response.status, phase: :read)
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

      if @observer
        Instrumentation.measure(@observer, :retry) { sleep(delay) }
      else
        sleep(delay)
      end
    end
  end
end
