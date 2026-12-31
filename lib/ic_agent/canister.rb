# frozen_string_literal: true

require_relative 'ast/compiler'
require_relative 'typed_call'

module IcAgent
  class Canister
    # At most 1 MiB of source (32 entries, 32 KiB each). No agent,
    # metadata lookup, request, credential or invocation state is shared.
    TABLES = {}
    TABLE_LOCK = Mutex.new
    private_constant :TABLES, :TABLE_LOCK

    def self.compiled_table(source, digest)
      return Ast::Compiler.compile(source) if source.bytesize > 32_768

      key = [digest, source.encoding]
      hit = TABLE_LOCK.synchronize { TABLES[key] }
      return hit if hit

      table = Ractor.make_shareable(Ast::Compiler.compile(source))
      TABLE_LOCK.synchronize do
        TABLES.shift if TABLES.size >= 32 && !TABLES.key?(key)
        TABLES[key] ||= table
      end
    end
    private_class_method :compiled_table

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

      @candid = @candid.dup.freeze
      @did_sha256 = Digest::SHA256.hexdigest(@candid).freeze
      @service = Canister.send(:compiled_table, @candid, @did_sha256)
      @service.each_key do |method_name|
        next if respond_to?(method_name, true) || method_name.empty? || method_name.include?("\0")

        define_singleton_method(method_name) { |*values| invoke(method_name, *values) }
      end
    end

    def invoke(name, *values)
      args, returns, mode, route = TypedCall.arguments(@service, @canister_id, name, values)
      operation = %w[query composite_query].include?(mode) ? :query_raw : :update_raw
      result = TypedCall.invoke(@agent, operation, @canister_id, name.to_s, args, returns, route, @options)
      result.is_a?(Array) ? result.map { |item| item.fetch('value') } : result
    end

    def query_async(name, *values, pool:, options: @options)
      raise ArgumentError, 'Async calls require a built-in Agent' unless @agent.instance_of?(Agent) && @agent.method(:query_raw).owner == Agent
      method = name.to_s.dup.freeze
      args, returns, mode, route = TypedCall.arguments(@service, @canister_id, method, values)
      raise ArgumentError, 'Expected a read-only method' unless %w[query composite_query].include?(mode)

      @agent.send(:schedule_candid, pool, TypedCall.validate(options) || @agent.send(:default_call_options, :query),
                  @canister_id, method, route, args, returns)
    end

    private

    # Legacy schema inspection only. Dispatch uses the compiled method table.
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
