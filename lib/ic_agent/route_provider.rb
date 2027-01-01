# frozen_string_literal: true

require_relative 'persistent_transport'
require_relative 'system_state'

module IcAgent
  # Transport multiplexer. Only Client decides if an operation may be retried.
  class RouteProvider
    Entry = Struct.new(:pool, :until_time, :active, :retired, :latency, :origin)
    private_constant :Entry

    def initialize(origins, strategy: :round_robin, max_concurrency: nil, per_origin: nil, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, &factory)
      raise ArgumentError, 'Invalid route strategy' unless %i[round_robin latency].include?(strategy)

      [max_concurrency, per_origin].compact.each do |n|
        raise ArgumentError unless n.is_a?(Integer) && n.positive?
      end
      @maximum = max_concurrency
      @per_origin = per_origin
      # A retired pool can still hold requests when the URL returns.
      @origin_counts = Hash.new(0)
      @active = 0
      @wake = ConditionVariable.new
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

    def stats
      @lock.synchronize do
        { active: @active, origins: @origins.size, closed: @closed, refresh_failed: !!@refresh_failed,
          cooling: @entries.values.count { |entry| entry.until_time > @clock.call } }.freeze
      end
    end

    def start(agent, target, interval: 300)
      raise ArgumentError unless interval.is_a?(Numeric) && interval.real? && interval.finite? && interval.positive?
      @lock.synchronize do
        raise TransportError, 'Already started or closed' if @closed || @worker
        @worker = Thread.new do
          loop do
            break if @lock.synchronize { @closed }
            begin
              discover!(agent, target)
              failed = false
            rescue StandardError
              failed = true
            end
            @lock.synchronize do
              @refresh_failed = failed
              @wake.wait(@lock, interval) unless @closed
            end
          end
        end
      end
      self
    end

    def close
      replace([].freeze, closing: true)
      worker = @lock.synchronize do
        @wake.broadcast
        @worker
      end
      if worker && worker != Thread.current && !worker.join(2)
        raise TimeoutError, 'Route refresh still active'
      end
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

        # A single origin is also the fallback when cooling down.
        if @origins.one?
          url = @origins.first
          raise TransportError, 'Route capacity reached' if (@maximum && @active >= @maximum) ||
                                                          (@per_origin && @origin_counts[url] >= @per_origin)
          return reserve(url)
        end

        now = @clock.call
        order = @origins.rotate(@cursor)
        order.reject! { |url| @origin_counts[url] >= @per_origin } if @per_origin
        raise TransportError, 'Route capacity reached' if order.empty? || (@maximum && @active >= @maximum)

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
        reserve(url)
      end
    end

    def reserve(url)
      entry = @entries[url] ||= Entry.new(@factory.call(url), 0, 0, false, nil, url)
      @origin_counts[url] += 1 if @per_origin
      @active += 1
      entry.active += 1
      entry
    end

    def release(entry, failed, elapsed)
      dispose = @lock.synchronize do
        entry.until_time = @clock.call + 2 if failed
        entry.latency = Float::INFINITY if @strategy == :latency && !elapsed && !entry.latency
        if elapsed
          entry.latency = entry.latency&.finite? ? entry.latency * 0.8 + elapsed * 0.2 : elapsed
        end
        if @per_origin
          @origin_counts[entry.origin] -= 1
          @origin_counts.delete(entry.origin) if @origin_counts[entry.origin].zero?
        end
        @active -= 1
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
