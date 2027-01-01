# frozen_string_literal: true

module IcAgent
  module AI
    # Builds v1_chat inputs for a caller-controlled proxy. Never executes tools.
    class Client
      def initialize(directory, tools: {}, models: nil)
        unless models.nil?
          raise ArgumentError unless models.is_a?(Hash) && models.size.between?(1, 64)
          @models = models.to_h do |name, features|
            raise ArgumentError unless name.is_a?(String) && name.bytesize.between?(1, 128) &&
                                       features.is_a?(Array) && features.include?(:chat) && (features - %i[chat tools structured]).empty?

            [name.dup.freeze, features.uniq.freeze]
          end.freeze
        end
        @directory = directory
        raise ArgumentError unless tools.is_a?(Hash) && tools.size <= 16

        @tools = tools.to_h do |name, keys|
          unless valid_name?(name) && keys.is_a?(Array) && keys.size <= 32 && keys.uniq.size == keys.size && keys.all? { |key| valid_name?(key) }
            raise ArgumentError, 'Expected unique tool and argument names'
          end
          [name.dup.freeze, keys.map { |key| key.dup.freeze }.freeze]
        end.freeze
      end

      def capabilities(model)
        @models&.fetch(model) { raise ArgumentError, 'Unknown model' }
      end

      def chat(messages:, model:, max_cycles:)
        unless model.is_a?(String) && model.bytesize.between?(1, 128) && messages.is_a?(Array) && messages.size.between?(1, 64)
          raise ArgumentError, 'Invalid chat request'
        end
        features = capabilities(model)
        raise ArgumentError, 'Model lacks tools' if features && !@tools.empty? && !features.include?(:tools)

        definitions = @tools.map do |name, keys|
          fields = keys.map { |k| { 'name' => k, 'type' => 'string', 'description' => [], 'enum' => [] } }
          parameters = { 'type' => 'object', 'properties' => [fields], 'required' => [keys] }
          { 'function' => { 'name' => name, 'description' => [], 'parameters' => [parameters] } }
        end
        args = { 'model' => model, 'messages' => messages, 'tools' => definitions.empty? ? [] : [definitions] }
        @directory.send(:plan, :llm, 'v1_chat', [args], max_cycles)
      end

      # Costs must come from the application proxy, never from the model.
      def decode(plan, bytes, spent_cycles:, deadline:)
        raise ArgumentError unless plan.method_name == 'v1_chat' && spent_cycles.is_a?(Integer) && spent_cycles.between?(0, plan.max_cycles)
        raise TimeoutError unless Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline

        message = @directory.decode_proxy(plan, bytes).fetch('message')
        ids = {}
        raise ProtocolError unless message.fetch('tool_calls').size <= 16
        argument_bytes = 0
        message.fetch('tool_calls').each do |call|
          id = call.fetch('id')
          raise ProtocolError, 'Invalid tool ID' unless id.bytesize.between?(1, 256) && !ids[id]

          ids[id] = true
          fn = call.fetch('function')
          keys = @tools[fn.fetch('name')]
          names = fn.fetch('arguments').map do |argument|
            argument_bytes += argument.fetch('value').bytesize
            raise ProtocolError, 'Tool argument budget exceeded' if argument_bytes > 65_536

            argument.fetch('name')
          end
          raise ProtocolError, 'Unexpected tool or parameters' unless keys && names.sort == keys.sort
        end
        raise TimeoutError unless Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline

        Ractor.make_shareable(message)
      end

      def inspect
        '#<IcAgent::AI::Client>'
      end

      private

      def session_agent
        @directory.send(:session_agent) if @directory.is_a?(PublicCanisters)
      end

      def valid_name?(name)
        name.is_a?(String) && name.match?(/\A[a-zA-Z_][a-zA-Z0-9_]{0,63}\z/)
      end
    end
  end
end

module IcAgent
  module AI
    # Single-owner conversation. No automatic dispatch, retries or tool calls.
    class Session
      attr_reader :remaining, :turns

      def initialize(client, model:, max_turns:, max_cycles:, timeout: 30, context_bytes: 4 << 20)
        raise ArgumentError unless max_turns.is_a?(Integer) && max_turns.between?(1, 32)
        raise ArgumentError unless max_cycles.is_a?(Integer) && max_cycles.positive?
        raise ArgumentError unless timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout.positive?
        raise ArgumentError unless model.is_a?(String) && model.bytesize.between?(1, 128)

        raise ArgumentError unless context_bytes.is_a?(Integer) && context_bytes.between?(1, 4 << 20)
        @context_left = context_bytes
        @client = client
        if client.is_a?(Client)
          client.capabilities(model)
          agent = client.send(:session_agent)
          @session_owner = self.class.send(:owner, agent) if agent.instance_of?(Agent)
        end
        @model = model.dup.freeze
        @limit = max_turns
        @remaining = max_cycles
        @deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
        @messages = []
        @turns = 0
        @tool_ids = {}
      end

      def prompt(text, max_cycles: @remaining)
        check!
        raise ProtocolError, 'Pending or exhausted session' if @pending || @awaiting || @turns >= @limit
        text = context_text(text)
        raise ArgumentError if text.empty?
        raise ArgumentError unless max_cycles.is_a?(Integer) && max_cycles.between?(1, @remaining)

        raise ProtocolError, 'Context budget exceeded' if text.bytesize > @context_left
        message = { 'user' => { 'content' => text } }
        plan = @client.chat(messages: @messages + [message], model: @model, max_cycles: max_cycles)
        @context_left -= text.bytesize
        @messages << message
        @remaining -= max_cycles
        @pending = plan
      end

      def accept(plan, bytes, spent_cycles:)
        check!
        raise ProtocolError, 'Unexpected plan' unless @pending && @pending.equal?(plan)
        # A malformed reply consumes the reservation and closes this session.
        @pending = nil
        @closed = true
        message = @client.decode(plan, bytes, spent_cycles: spent_cycles, deadline: @deadline)
        cost = JSON.generate(message).bytesize
        raise ProtocolError, 'Context budget exceeded' if cost > @context_left

        @context_left -= cost
        ids = message.fetch('tool_calls').map { |call| call.fetch('id') }
        raise ProtocolError, 'Reused tool ID' if ids.any? { |id| @tool_ids.key?(id) }
        ids.each { |id| @tool_ids[id] = true }
        @awaiting = ids unless ids.empty?
        @remaining += plan.max_cycles - spent_cycles
        @messages << { 'assistant' => message }
        @turns += 1
        @closed = false
        message
      end

      # Accept results supplied by the caller. Never invoke a model-selected tool.
      def tool_results(results)
        check!
        raise ProtocolError unless @awaiting && results.is_a?(Hash) && @awaiting.size == results.size
        raise ProtocolError if @messages.size + results.size >= 64

        cost = 0
        messages = @awaiting.map do |id|
          text = results.fetch(id) { raise ProtocolError, 'Unmatched tool result' }
          text = context_text(text)

          cost += id.bytesize + text.bytesize
          { 'tool' => { 'tool_call_id' => id, 'content' => text } }
        end
        raise ProtocolError if cost > @context_left

        @messages.concat(messages)
        @context_left -= cost
        @awaiting = nil
        nil
      end

      def cancel
        @closed = true
        @pending = nil
        nil
      end

      def inspect
        '#<IcAgent::AI::Session>'
      end
      alias to_s inspect

      private

      def context_text(value)
        raise ArgumentError unless value.is_a?(String) && value.bytesize <= 65_536

        text = value.encode(Encoding::UTF_8)
        raise ArgumentError unless text.valid_encoding? && text.bytesize <= 65_536

        text.freeze
      rescue EncodingError
        raise ArgumentError, 'Invalid context text', cause: nil
      end

      def check!
        raise TimeoutError if @closed || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= @deadline
      end
    end
  end
end

module IcAgent
  module AI
    # Strict bounded output for read-only consumers. No coercion or dispatch.
    def self.structured_output(message, schema:)
      raise ArgumentError unless schema.is_a?(Hash) && schema.size.between?(1, 32)
      raise ProtocolError unless message.is_a?(Hash) && message['tool_calls'] == []
      content = message.fetch('content')
      raise ProtocolError unless content.is_a?(Array) && content.size == 1 && content.first.is_a?(String) &&
                                 content.first.bytesize <= 65_536

      data = JSON.parse(content.first, max_nesting: 10, object_class: UniqueFields)
      validate_output(data, schema, 0)
      Ractor.make_shareable(data.to_h)
    rescue JSON::ParserError, KeyError
      raise ProtocolError, 'Invalid model output', cause: nil
    end

    def self.validate_output(value, schema, depth)
      raise ProtocolError if depth > 8
      case schema
      when Hash
        raise ArgumentError unless schema.size.between?(1, 32)
        raise ProtocolError unless value.is_a?(Hash) && value.size == schema.size

        schema.each do |name, kind|
          raise ArgumentError unless name.is_a?(String)
          validate_output(value.fetch(name), kind, depth + 1)
        end
      when Array
        raise ArgumentError unless schema.size == 1
        raise ProtocolError unless value.is_a?(Array) && value.size <= 128
        value.each { |item| validate_output(item, schema.first, depth + 1) }
      when :string then raise ProtocolError unless value.is_a?(String)
      when :integer then raise ProtocolError unless value.is_a?(Integer)
      when :boolean then raise ProtocolError unless value.equal?(true) || value.equal?(false)
      else raise ArgumentError
      end
    end
    private_class_method :validate_output

    class UniqueFields < Hash
      def []=(key, value)
        raise ProtocolError if key?(key)

        super
      end
    end
    private_constant :UniqueFields
  end
end

module IcAgent
  module AI
    # Query as the current caller, with no cross-request result cache.
    class Account
      def initialize(agent)
        raise ArgumentError unless agent.instance_of?(Agent) && agent.verify_query_signatures?

        @agent = agent
        @sender = agent.get_principal.to_str.freeze
        raise ArgumentError if @sender == Principal.anonymous.to_str

        @entry = PublicCanisters.new(agent, network: :ic).ai.fetch(:llm)
        @schema = Ast::Compiler.compile(File.read(File.join(__dir__, 'public_canisters/registry/llm.did')))
      end

      def profile
        read('v1_profile')
      end

      # Only metadata is returned. An absent limit differs from a zero cap.
      def api_keys(now_ns: Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond))
        raise ArgumentError unless now_ns.is_a?(Integer) && now_ns >= 0

        read('v1_apikey_list').map do |row|
          deadline = row.fetch('expires_at').first
          row.merge('expired' => deadline && now_ns >= deadline).freeze
        end.freeze
      end

      def granted_allowances
        rows = read('v1_allowance_list_granted')
        raise VerificationError unless rows.all? { |row| row.fetch('payer') == @sender }

        rows
      end

      def inspect
        '#<IcAgent::AI::Account>'
      end
      alias to_s inspect

      private

      def read(method)
        agent = @agent.send(:operation_copy)
        raise VerificationError unless agent.get_principal.to_str == @sender && agent.verify_query_signatures?
        inputs, returns, mode = @schema.fetch(method)
        raise ProtocolError unless inputs.empty? && mode == 'query' && @entry.fetch('methods').fetch(method) == 'query'

        bytes = agent.query_bytes(@entry.fetch('canister'), method, Candid.encode_bytes([]))
        raise ProtocolError if bytes.bytesize > 2 << 20

        Ractor.make_shareable(Candid.decode_bytes(bytes, returns, exact_arity: true).first.fetch('value'))
      end
    end
  end
end

require_relative 'ai_state'
