# frozen_string_literal: true

module IcAgent
  module Protocol
    module Updates
      # Distinguish a local stop before HTTP dispatch from an uncertain write.
      class SubmissionStopped < StandardError; end
      private_constant :SubmissionStopped

      protected

      def run_submission(target, method, arg, returns, route, timeout, binary, cancelled, recovery_context = nil, recovery_store = nil)
        # build_receipt resets the reply mode independently of the input format.
        @binary_call = binary
        check = lambda do
          raise SubmissionStopped if cancelled.call
        end if cancelled
        run_update(target, method, arg, returns, route, true, recovery_context, recovery_store: recovery_store, timeout: timeout, &check)
      rescue SubmissionStopped
        raise TimeoutError, 'Cancelled before submission', cause: nil
      end

      def run_update(target, method, arg, returns, route, receipt = false, recovery_context = nil, recovery_store: nil, **options, &before_send)
        options[:timeout] = @config.update_timeout if @config && !options.key?(:timeout)
        delay, timeout = polling_options(**options)
        deadline = monotonic + timeout
        target = snapshot_target(target)
        route = snapshot_target(route) if route
        eid = route || target
        returns = returns.dup.freeze if returns.is_a?(Array)
        pending_id = staging = nil
        sign = lambda do
          before_send&.call
          signed = signed_call(:call, target, method, arg, route)
          before_send&.call
          unless recovery_store.nil?
            pending_id = signed.first.dup.freeze
            if recovery_store.instance_of?(FileRecovery)
              recovery_store.persist(recovery_context, pending_id) { |file| staging = file.dup }
            else
              recovery_store.persist(recovery_context, pending_id)
            end
            before_send&.call
          end
          signed
        end
        id, data = timeout.zero? ? sign.call : prepare_before(deadline, &sign)
        run = lambda do
          guard = before_send if before_send && method(:submit).owner == Agent
          response = submit(eid, id, data, &guard)
          terminal = synchronous_result(response, eid, id)
          next build_receipt(eid, id, returns, terminal) if receipt

          terminal ||= poll(eid, id, delay: delay, timeout: [deadline - monotonic, 0].max)
          update_result(terminal, id, returns)
        end
        timeout.zero? ? run.call : within_deadline(deadline, id, &run)
      rescue SubmissionStopped, TimeoutError => e
        if pending_id && (!id || e.is_a?(SubmissionStopped))
          begin
            recovery_store.send(:discard_unsent, staging) if staging
          rescue IOError, SystemCallError => cleanup
            failure = cleanup.class
          end
          message = e.is_a?(SubmissionStopped) ? 'Cancelled before submission' : 'Deadline reached before submission'
          raise TimeoutError.new(message, request_id: pending_id, phase: :before_submit, cause_class: failure), cause: nil
        end
        raise unless id && e.is_a?(TimeoutError)

        raise unknown_transport(e, id, recovery_context), cause: nil
      rescue UnknownOutcomeError => e
        # A user callback can propagate the failure of an unrelated write.
        # Attach context only to this operation's signed request.
        raise unless id
        raise e.with_request_id(id), cause: nil unless recovery_context
        raise unless id == e.request_id

        raise e.send(:with_recovery_context, recovery_context), cause: nil
      rescue TransportError => e
        raise unless id

        raise unknown_transport(e, id, recovery_context), cause: nil
      rescue Error => e
        raise unless id

        raise e.with_request_id(id), cause: nil
      ensure
        staging&.close
      end

      def build_receipt(route, id, returns, terminal, bytes: false)
        @binary_call = bytes
        returns = returns.dup.freeze if returns.is_a?(Array)
        UpdateReceipt.new(id, snapshot_target(route), terminal) do |receipt, timeout, delay, cancelled, &fetch|
          polling_options(delay: delay, timeout: timeout)
          wait_for_receipt(receipt, returns, timeout, delay, cancelled, &fetch)
        end
      end

      private

      def unknown_transport(error, id, context)
        outcome = UnknownOutcomeError.new('Update status unavailable', request_id: id,
                                          cause_class: error.cause_class || error.class)
        context ? outcome.send(:with_recovery_context, context) : outcome
      end

      def wait_for_receipt(receipt, returns, timeout, delay, cancelled)
        id = receipt.request_id
        deadline = monotonic + timeout
        run = lambda do
          begin
            check_cancelled(cancelled, id)
            read = -> { poll_until(receipt.effective_id, id, delay, deadline - monotonic, cancelled) }
            terminal = yield read
          rescue RejectError => e
            # A callback or read_state rejection is not the update's terminal status.
            raise UnknownOutcomeError.new('Update status unavailable', request_id: id, cause_class: e.class), cause: nil
          end
          update_result(terminal, id, returns)
        end
        timeout.zero? ? run.call : within_deadline(deadline, id, &run)
      rescue TransportError => e
        raise UnknownOutcomeError.new('Update status unavailable', request_id: id,
                                      cause_class: e.cause_class || e.class), cause: nil
      rescue Error => e
        raise e.with_request_id(id), cause: nil
      end

      def check_cancelled(cancelled, id)
        return unless cancelled&.call

        raise UnknownOutcomeError.new('Local wait cancelled', request_id: id)
      end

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
        status, result, code, error_code = terminal
        case status
        when 'rejected'
          raise RejectError.new(request_id: id, reject_message: result.dup, reject_code: code, source: :certified,
                                error_code: error_code)
        when 'replied'
          decode_reply(result.dup, returns)
        when 'done'
          raise UnknownOutcomeError.new('Update result no longer available', request_id: id)
        else
          raise UnknownOutcomeError.new('Update polling deadline reached', request_id: id, cause_class: TimeoutError)
        end
      end

      def poll_until(canister_id, req_id, delay, timeout, cancelled = nil)
        deadline = monotonic + timeout
        status = nil
        while monotonic < deadline
          check_cancelled(cancelled, req_id)
          status, cert = within_deadline(deadline, req_id) { request_status_raw(canister_id, req_id) }
          return terminal_result(status, cert, req_id) if %w[replied rejected done].include?(status)
          unless status.nil? || %w[unknown received processing].include?(status)
            raise ProtocolError.new('Invalid update status', request_id: req_id)
          end

          remaining = deadline - monotonic
          if cancelled
            wake = [deadline, monotonic + delay].min
            while (pause = wake - monotonic).positive?
              check_cancelled(cancelled, req_id)
              sleep([pause, 0.05].min)
            end
          elsif remaining.positive?
            sleep([delay, remaining].min)
          end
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
