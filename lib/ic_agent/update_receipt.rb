# frozen_string_literal: true

module IcAgent
  # Holds the verified terminal bytes or enough context for status reads only.
  class UpdateReceipt
    attr_reader :request_id, :effective_id

    def initialize(id, route, terminal, &waiter)
      @request_id = id.b.freeze
      @effective_id = route.is_a?(String) ? route.dup.freeze : route
      @terminal = terminal
      @waiter = waiter
      @lock = Mutex.new
    end

    def inspect
      "#<#{self.class}>"
    end

    def wait(timeout: DEFAULT_POLL_TIMEOUT_SECS, delay: 1, cancelled: nil)
      @waiter.call(self, timeout, delay, cancelled) do |read|
        next @terminal if timeout.zero? && @terminal
        next [nil, nil] if timeout.zero?

        with_reader_lock(cancelled) do
          unless @terminal
            result = read.call
            @terminal = result if %w[replied rejected done].include?(result.first)
          end
          @terminal || result
        end
      end
    end

    private

    # A cancelled follower must not block behind another waiter's network read.
    def with_reader_lock(cancelled)
      return @lock.synchronize { yield } unless cancelled

      loop do
        raise UnknownOutcomeError.new('Local wait cancelled', request_id: @request_id) if cancelled.call
        if @lock.try_lock
          begin
            raise UnknownOutcomeError.new('Local wait cancelled', request_id: @request_id) if cancelled.call

            return yield
          ensure
            @lock.unlock
          end
        end
        sleep 0.05
      end
    end
  end
end
