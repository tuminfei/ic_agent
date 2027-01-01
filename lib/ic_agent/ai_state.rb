# frozen_string_literal: true

module IcAgent
  module AI
    class Session
      # The host supplies a single-use revision from its own durable store.
      # This token authenticates context, it does not encrypt it or grant spending.
      def export_state(agent:, key:, revision:)
        check!
        raise ProtocolError, 'Cannot suspend an incomplete turn' if @pending || @awaiting

        binding = self.class.send(:binding_for, agent, key, revision)
        verify_owner!(agent)

        ttl = @deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        expires = Time.now.to_f + ttl
        body = JSON.generate([@model, @turns, @limit, @remaining, @context_left, expires, @messages, @tool_ids])
        raise ProtocolError if body.bytesize > 8 << 20

        mac = OpenSSL::HMAC.hexdigest('SHA256', key, binding + body)
        @closed = true
        "#{mac}.#{body}".freeze
      end

      def self.restore(client, snapshot:, agent:, key:, revision:, model:, max_cycles:, timeout: 30)
        binding = binding_for(agent, key, revision)
        raise VerificationError unless snapshot.is_a?(String) && snapshot.bytesize.between?(66, (8 << 20) + 65)

        token = snapshot.b.freeze
        body = token.byteslice(65..)
        mac = OpenSSL::HMAC.hexdigest('SHA256', key, binding.b + body)
        raise VerificationError unless OpenSSL.fixed_length_secure_compare("#{mac}.", token.byteslice(0, 65))

        name, turns, limit, remaining, context, expires, messages, ids = JSON.parse(body, max_nesting: 32)
        raise VerificationError unless name == model && max_cycles.is_a?(Integer) && remaining.between?(1, max_cycles)
        raise ProtocolError unless turns < limit && context.positive?
        raise ArgumentError unless timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout.positive?

        ttl = expires - Time.now.to_f
        raise TimeoutError unless ttl.positive?

        session = new(client, model: name, max_turns: limit, max_cycles: remaining,
                      timeout: [ttl, timeout].min, context_bytes: context)
        session.send(:verify_owner!, agent)

        session.instance_variable_set(:@messages, messages)
        session.instance_variable_set(:@turns, turns)
        session.instance_variable_set(:@tool_ids, ids)
        session
      end

      def verify_owner!(agent)
        current = @client.send(:session_agent) if @client.is_a?(Client)
        raise VerificationError unless current.instance_of?(Agent) && current.verify_query_signatures? &&
                                       @session_owner == self.class.send(:owner, current) &&
                                       @session_owner == self.class.send(:owner, agent)
      end
      private :verify_owner!

      def self.owner(agent)
        [agent.get_principal.to_str, Digest::SHA256.hexdigest(agent.root_key)].freeze
      end

      def self.binding_for(agent, key, revision)
        raise ArgumentError unless agent.instance_of?(Agent) && agent.verify_query_signatures?
        raise ArgumentError unless key.is_a?(String) && key.bytesize == 32
        raise ArgumentError unless revision.is_a?(String) && revision.bytesize.between?(1, 128)

        sender = agent.get_principal.to_str
        raise ArgumentError if sender == Principal.anonymous.to_str

        JSON.generate(['ic_agent/ai/v1', sender, Digest::SHA256.hexdigest(agent.root_key), revision])
      end
      private_class_method :binding_for, :owner
    end
  end
end
