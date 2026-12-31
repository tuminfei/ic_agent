# frozen_string_literal: true

module IcAgent
  class Error < StandardError
    attr_reader :request_id, :cause_class, :http_status, :phase

    def initialize(message = nil, request_id: nil, cause_class: nil, http_status: nil, phase: nil)
      @http_status = http_status
      @phase = phase
      @request_id = request_id&.b&.freeze
      @cause_class = cause_class
      super(message)
    end

    # Polling errors must identify the original update, not the read_state call.
    def with_request_id(id)
      copy = dup
      copy.instance_variable_set(:@request_id, id.b.freeze)
      copy
    end
  end

  class ValueError < Error; end
  class TypeError < Error; end
  class AgentError < Error; end
  class BaseException < Error; end

  class TransportError < AgentError; end
  class TimeoutError < TransportError; end
  class UnknownOutcomeError < AgentError; end
  class ProtocolError < ValueError; end
  class DecodeError < ProtocolError; end
  class VerificationError < AgentError; end

  class RejectError < AgentError
    attr_reader :reject_code, :reject_message, :source, :error_code

    def initialize(request_id:, reject_code: nil, reject_message: nil, source: :query, error_code: nil)
      @error_code = error_code.dup.freeze if error_code.is_a?(String) && /\AIC[0-9]{4}\z/.match?(error_code.b)
      @source = source
      @reject_code = reject_code
      @reject_message = reject_message
      super('Canister rejected request', request_id: request_id, phase: source == :query ? :query : :update)
    end
  end
end
