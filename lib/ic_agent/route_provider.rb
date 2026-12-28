# frozen_string_literal: true

require_relative 'persistent_transport'
require_relative 'system_state'

module IcAgent
  # Transport multiplexer. Only Client decides if an operation may be retried.
  class RouteProvider
    Entry = Struct.new(:pool, :until_time, :active, :retired)
    private_constant :Entry

    def initialize(origins, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, &factory)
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

    def request(method, path, **options)
      entry = acquire
      response = entry.pool.request(method, path, **options)
      failed = [429, 503].include?(response.status)
      response
    rescue TransportError
      failed = true
      raise
    ensure
      release(entry, failed) if entry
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
        url = order.find { |key| !@entries.key?(key) || @entries[key].until_time <= now } || order.first
        @cursor = (@origins.index(url) + 1) % @origins.size
        entry = @entries[url] ||= Entry.new(@factory.call(url), 0, 0, false)
        entry.active += 1
        entry
      end
    end

    def release(entry, failed)
      dispose = @lock.synchronize do
        entry.until_time = @clock.call + 2 if failed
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
