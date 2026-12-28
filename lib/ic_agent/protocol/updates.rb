# frozen_string_literal: true

module IcAgent
  module Protocol
    module Updates
      protected

      def run_update(target, method, arg, returns, route, **options)
        delay, timeout = polling_options(**options)
        deadline = monotonic + timeout
        eid = route || target
        eid = eid.dup.freeze if eid.is_a?(String)
        returns = returns.dup.freeze if returns.is_a?(Array)
        sign = -> { signed_call(:call, target, method, arg, route) }
        id, data = timeout.zero? ? sign.call : prepare_before(deadline, &sign)
        run = lambda do
          response = submit(eid, id, data)
          terminal = synchronous_result(response, eid, id)
          terminal ||= poll(eid, id, delay: delay, timeout: [deadline - monotonic, 0].max)
          update_result(terminal, id, returns)
        end
        timeout.zero? ? run.call : within_deadline(deadline, id, &run)
      rescue TransportError => e
        raise unless id

        raise UnknownOutcomeError.new('Update status unavailable', request_id: id,
                                      cause_class: e.cause_class || e.class), cause: nil
      rescue Error => e
        raise unless id

        raise e.with_request_id(id), cause: nil
      end

      private

      def prepare_before(deadline)
        budget = deadline - monotonic
        raise Timeout::Error unless budget.positive?

        result = Timeout.timeout(budget) { yield }
        raise Timeout::Error if monotonic >= deadline

        result
      rescue Timeout::Error
        raise TimeoutError, 'Deadline reached before submission', cause: nil
      end

      def update_result(terminal, id, returns)
        status, result, code = terminal
        case status
        when 'rejected'
          raise RejectError.new(request_id: id, reject_message: result, reject_code: code, source: :certified)
        when 'replied'
          decode_reply(result, returns)
        when 'done'
          raise UnknownOutcomeError.new('Update result no longer available', request_id: id)
        else
          raise UnknownOutcomeError.new('Update polling deadline reached', request_id: id, cause_class: TimeoutError)
        end
      end

      def poll_until(canister_id, req_id, delay, timeout)
        deadline = monotonic + timeout
        status = nil
        while monotonic < deadline
          status, cert = within_deadline(deadline, req_id) { request_status_raw(canister_id, req_id) }
          return terminal_result(status, cert, req_id) if %w[replied rejected done].include?(status)
          unless status.nil? || %w[unknown received processing].include?(status)
            raise ProtocolError.new('Invalid update status', request_id: req_id)
          end

          remaining = deadline - monotonic
          sleep([delay, remaining].min) if remaining.positive?
        end
        [status, nil]
      end

      def within_deadline(deadline, request_id)
        remaining = deadline - monotonic
        raise Timeout::Error unless remaining.positive?

        Timeout.timeout(remaining) { yield }
      rescue Timeout::Error
        raise UnknownOutcomeError.new('Update deadline reached', request_id: request_id,
                                      cause_class: TimeoutError), cause: nil
      end

      def monotonic
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def polling_options(delay: 1, timeout: IcAgent::DEFAULT_POLL_TIMEOUT_SECS)
        unless [delay, timeout].all? { |n| n.is_a?(Numeric) && n.real? && n.finite? } && delay.positive? && timeout >= 0
          raise ArgumentError, 'Invalid polling options'
        end

        [delay, timeout]
      end
    end
  end
end
