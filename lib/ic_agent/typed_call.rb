# frozen_string_literal: true

module IcAgent
  class CallOptions
    attr_reader :timeout, :cancelled

    def initialize(timeout: DEFAULT_POLL_TIMEOUT_SECS, cancelled: nil)
      unless timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout >= 0
        raise ArgumentError, 'Expected a finite, nonnegative timeout'
      end
      raise ArgumentError, 'Expected cancellation callback' unless cancelled.nil? || cancelled.respond_to?(:call)

      @timeout = timeout
      @cancelled = cancelled
      freeze
    end
  end

  # Select the adapter before encoding. Never retry on dispatch errors.
  module TypedCall
    # Only the zero-argument encoding is independent of the actor and its DID.
    EMPTY_ARGS = "DIDL\x00\x00".b.freeze
    private_constant :EMPTY_ARGS

    def self.check_update(agent, target, signature)
      unless agent.instance_of?(Agent) && agent.method(:update_raw).owner == Agent && signature.last.nil? &&
             target.is_a?(String) && !Principal.from_str(target).bytes.empty?
        raise ArgumentError, 'Expected ordinary update and built-in Agent'
      end
    end

    def self.encode(args)
      args.empty? ? EMPTY_ARGS : Candid.encode_bytes(args)
    end

    def self.validate(options)
      raise ArgumentError, 'Expected CallOptions' unless options.nil? || options.is_a?(CallOptions)

      options
    end

    def self.arguments(service, canister_id, name, values)
      types, returns, mode = service.fetch(name.to_s)
      raise ArgumentError, 'Arguments length not match' unless values.size == types.size

      args = types.zip(values).map { |type, value| { type: type, value: value } }
      route = canister_id
      if route == 'aaaaa-aa' && values.first.is_a?(Hash)
        route = values.first['canister_id'] || values.first[:canister_id] || route
      end
      [args, returns, mode, route]
    end

    def self.invoke(agent, operation, id, name, args, returns, route, options)
      if agent.instance_of?(Agent) && agent.method(operation).owner == Agent
        timeout = options&.timeout || agent.send(:configured_timeout, operation == :query_raw ? :query : :update)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout if timeout
        raise TimeoutError, 'Cancelled before encoding' if options&.cancelled&.call

        observer = agent.send(:observer)
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC) if observer
        begin
          bytes = encode(args)
        ensure
          Instrumentation.emit(observer, :encode, start, !bytes.nil?) if start
        end
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC) if deadline
        raise TimeoutError, 'Deadline reached before dispatch' if remaining && !remaining.positive?

        agent.invoke_candid(operation, id, name, bytes, returns, route, timeout: remaining, cancelled: options&.cancelled)
      else
        raise ArgumentError, 'CallOptions require the built-in Agent' if options

        agent.public_send(operation, id, name, Candid.encode(args), returns.dup, route)
      end
    end
  end
  private_constant :TypedCall
end
