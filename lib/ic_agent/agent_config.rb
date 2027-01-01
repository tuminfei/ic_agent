# frozen_string_literal: true

module IcAgent
  # Optional policy for a block-scoped HTTPS transport. A slot belongs to
  # one HTTP exchange, never to a query waiting for an authentication read.
  class AgentConfig
    attr_reader :max_concurrency, :per_origin, :query_timeout, :update_timeout,
                :delegation_age, :read_retries, :strategy, :observer, :max_response_bytes

    def initialize(max_concurrency: 16, per_origin: 4, query_timeout: 30, update_timeout: 60,
                   delegation_age: 14 * 86_400, read_retries: 0, strategy: :round_robin, observer: nil, max_response_bytes: nil)
      @max_response_bytes = HttpTransport::Body.validate(max_response_bytes)
      raise ArgumentError unless max_concurrency.is_a?(Integer) && max_concurrency.between?(1, 64)
      raise ArgumentError unless per_origin.is_a?(Integer) && per_origin.between?(1, max_concurrency)
      raise ArgumentError unless [query_timeout, update_timeout].all? do |n|
        n.is_a?(Numeric) && n.real? && n.finite? && n.positive?
      end
      raise ArgumentError unless delegation_age.is_a?(Integer) && delegation_age.between?(1, 14 * 86_400)
      raise ArgumentError unless read_retries.is_a?(Integer) && read_retries.between?(0, 3)
      raise ArgumentError unless %i[round_robin latency].include?(strategy)
      raise ArgumentError unless observer.nil? || observer.respond_to?(:call)

      @max_concurrency = max_concurrency
      @per_origin = per_origin
      @query_timeout = query_timeout
      @update_timeout = update_timeout
      @delegation_age = delegation_age
      @read_retries = read_retries
      @strategy = strategy
      @observer = observer
      freeze
    end

    def open(identity, origins: ['https://ic0.app'], root_key: IcAgent::IC_ROOT_KEY, native_bls: nil)
      raise ArgumentError, 'Expected an agent block' unless block_given?

      routes = RouteProvider.new(origins, strategy: strategy, max_concurrency: max_concurrency, per_origin: per_origin) do |url|
        PersistentTransport.new(url, size: per_origin, observer: observer, max_response_bytes: max_response_bytes)
      end
      client = Client.new(transport: routes, read_retries: read_retries, observer: observer)
      yield Agent.new(identity, client, nil, 300, root_key, config: self, native_bls: native_bls)
    ensure
      routes&.close
    end

    def inspect
      "#<IcAgent::AgentConfig max_concurrency=#{max_concurrency} per_origin=#{per_origin} strategy=#{strategy}>"
    end
  end
end
