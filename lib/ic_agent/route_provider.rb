# frozen_string_literal: true

require_relative 'persistent_transport'
require_relative 'system_state'

module IcAgent
  # Transport multiplexer. Only Client decides if an operation may be retried.
  class RouteProvider
    Entry = Struct.new(:pool, :until_time, :active, :retired, :latency)
    private_constant :Entry

    def initialize(origins, strategy: :round_robin, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, &factory)
      raise ArgumentError, 'Invalid route strategy' unless %i[round_robin latency].include?(strategy)

      @strategy = strategy
      @selections = 0
      @explore = 0
      @explicit = normalize(origins)
      @origins = @explicit
      @factory = factory || ->(url) { PersistentTransport.new(url) }
      @clock = clock
      @entries = {}
      @lock = Mutex.new
      @cursor = 0
      @closed = false
    end

    def discover!(agent, target)
      nodes = SystemState.api_boundary_nodes(agent, target)
      origins = normalize(@explicit + nodes.map { |node| "https://#{node.fetch('domain')}" })
      replace(origins)
    rescue VerificationError, ProtocolError, TransportError, ArgumentError
      replace(@explicit)
      raise
    end

    def request(method, path, **options, &before_send)
      entry = acquire
      started = @clock.call if @strategy == :latency
      if before_send && !(entry.pool.is_a?(PersistentTransport) && entry.pool.method(:request).owner == PersistentTransport)
        before_send = nil
      end
      response = entry.pool.request(method, path, **options, &before_send)
      failed = [429, 503].include?(response.status)
      elapsed = @clock.call - started if started && response.status.between?(200, 299)
      response
    rescue TransportError
      failed = true
      raise
    ensure
      release(entry, failed, elapsed) if entry
    end

    def close
      replace([].freeze, closing: true)
      nil
    end

    private

    def normalize(origins)
      raise ArgumentError, 'Expected HTTPS origins' unless origins.is_a?(Array) && !origins.empty?

      list = origins.map do |origin|
        uri = URI.parse(origin)
        unless uri.is_a?(URI::HTTPS) && uri.host && !uri.userinfo && !uri.fragment && !uri.query &&
               ['', '/'].include?(uri.path) && uri.port.between?(1, 65_535)
          raise ArgumentError, 'Expected HTTPS origin'
        end

        uri.normalize.to_s.delete_suffix('/').freeze
      end.uniq
      raise ArgumentError, 'Too many origins' if list.size > 64

      list.freeze
    rescue URI::InvalidURIError
      raise ArgumentError, 'Invalid HTTPS origin', cause: nil
    end

    def acquire
      @lock.synchronize do
        raise TransportError, 'Routes closed' if @closed

        now = @clock.call
        order = @origins.rotate(@cursor)
        available = order.select { |key| !@entries.key?(key) || @entries[key].until_time <= now }
        url = available.first || order.first
        if @strategy == :latency && available.size > 1
          @selections += 1
          # Explore the next eligible origin periodically, even after recovery.
          if (@selections % 32).zero?
            url = @origins.rotate(@explore).find { |key| available.include?(key) } if available.size > 2
            @explore = (@origins.index(url) + 1) % @origins.size
          else
            url = available.min_by { |key| @entries[key]&.latency || -1 }
          end
        end
        @cursor = (@origins.index(url) + 1) % @origins.size
        entry = @entries[url] ||= Entry.new(@factory.call(url), 0, 0, false)
        entry.active += 1
        entry
      end
    end

    def release(entry, failed, elapsed)
      dispose = @lock.synchronize do
        entry.until_time = @clock.call + 2 if failed
        entry.latency = Float::INFINITY if @strategy == :latency && !elapsed && !entry.latency
        if elapsed
          entry.latency = entry.latency&.finite? ? entry.latency * 0.8 + elapsed * 0.2 : elapsed
        end
        entry.active -= 1
        entry.retired && entry.active.zero?
      end
      entry.pool.close if dispose
    end

    def replace(origins, closing: false)
      dispose = []
      @lock.synchronize do
        return if @closed

        @closed = closing
        @origins = origins
        @cursor = 0
        (@entries.keys - origins).each do |key|
          entry = @entries.delete(key)
          entry.retired = true
          dispose << entry.pool if entry.active.zero?
        end
      end
      dispose.each(&:close)
      nil
    end
  end
end
