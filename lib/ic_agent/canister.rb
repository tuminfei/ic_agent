# frozen_string_literal: true

require_relative 'ast/compiler'
require_relative 'typed_call'

module IcAgent
  class Canister
    # Constructor for the Canister class.
    #
    # Parameters:
    # - agent: An instance of the agent.
    # - canister_id: ID of the canister.
    # - candid: (Optional) The Candid description of the canister. If not provided, it will be queried.
    attr_reader :did_source, :did_sha256

    def initialize(agent, canister_id, candid = nil, version: nil, cache: {}, metadata: nil, options: nil)
      @options = TypedCall.validate(options)
      @agent = agent
      @canister_id = canister_id
      @did_source, @candid = resolve_did(candid, version, cache, metadata)
      raise ValueError, "Invalid DID from #{@did_source}" unless @candid.is_a?(String) && @candid.valid_encoding? && !@candid.strip.empty?

      @did_sha256 = Digest::SHA256.hexdigest(@candid)
      @service = Ast::Compiler.compile(@candid)
      @service.each_key do |method_name|
        next if respond_to?(method_name, true) || method_name.empty? || method_name.include?("\0")

        define_singleton_method(method_name) { |*values| invoke(method_name, *values) }
      end
    end

    def invoke(name, *values)
      args, returns, mode, route = call_arguments(name, values)
      operation = %w[query composite_query].include?(mode) ? :query_raw : :update_raw
      result = TypedCall.invoke(@agent, operation, @canister_id, name.to_s, args, returns, route, @options)
      result.is_a?(Array) ? result.map { |item| item.fetch('value') } : result
    end

    def query_async(name, *values, pool:, options: @options)
      raise ArgumentError, 'Async calls require a built-in Agent' unless @agent.instance_of?(Agent)
      method = name.to_s.dup.freeze
      args, returns, mode, route = call_arguments(method, values)
      raise ArgumentError, 'Expected a read-only method' unless %w[query composite_query].include?(mode)

      @agent.send(:schedule_candid, pool, TypedCall.validate(options) || CallOptions.new,
                  @canister_id, method, route, args, returns)
    end

    private

    def call_arguments(name, values)
      types, returns, mode = @service.fetch(name.to_s)
      raise ArgumentError, 'Arguments length not match' unless values.size == types.size

      args = types.zip(values).map { |type, value| { type: type, value: value } }
      route = @canister_id
      if route == 'aaaaa-aa' && values.first.is_a?(Hash)
        route = values.first['canister_id'] || values.first[:canister_id] || route
      end
      [args, returns, mode, route]
    end

    def service_param_child(parser, expression)
      root = parser.ic_type_by_name(expression)
      seen = root ? { expression => true } : {}
      unless root
        fragment = Ast::Parser.new
        fragment.parse("type Param = #{expression};")
        root = fragment.ic_types.first
      end
      refs = []
      pending = root.type_refer_items
      until pending.empty?
        name = pending.shift
        next if seen[name]

        seen[name] = true
        item = parser.ic_type_by_name(name)
        raise ValueError, 'Undefined DID type' unless item

        refs << name
        pending.concat(item.type_refer_items)
      end
      refs
    end

    def resolve_did(explicit, version, cache, metadata)
      return [:explicit, explicit] unless explicit.nil?

      key = [@canister_id, version]
      return [:cache, cache.fetch(key)] if version && cache.key?(key)

      public_did = metadata&.call(@canister_id)
      return [:metadata, public_did] unless public_did.nil?

      result = @agent.query_raw(@canister_id, '__get_candid_interface_tmp_hack', Candid.encode([]))
      [:legacy, result&.first&.fetch('value', nil)]
    end
  end

  class Actor < Canister
  end
end
