# frozen_string_literal: true

module IcAgent
  module Protocol
    module Updates
      private

      def perform_update(eid, req_id, data, return_type, kwargs)
        polling_options(**kwargs)
        timeout = kwargs.fetch(:timeout, DEFAULT_POLL_TIMEOUT_SECS)
        deadline = monotonic + timeout
        # Preserve the legacy timeout: 0 contract (submit once without polling).
        run = lambda do
          response = submit(eid, req_id, data)
          terminal = synchronous_result(response, eid, req_id)
          status, result, code = terminal || poll(eid, req_id, **kwargs.merge(timeout: [deadline - monotonic, 0].max))
          case status
          when 'rejected'
            raise RejectError.new(request_id: req_id, reject_message: result, reject_code: code, source: :certified)
          when 'replied'
            decode_reply(result, return_type)
          when 'done'
            raise UnknownOutcomeError.new('Update result no longer available', request_id: req_id)
          else
            raise UnknownOutcomeError.new('Update polling deadline reached', request_id: req_id,
                                          cause_class: TimeoutError)
          end
        end
        timeout.zero? ? run.call : within_deadline(deadline, req_id, &run)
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
