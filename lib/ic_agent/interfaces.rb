# frozen_string_literal: true

require 'json'
require_relative 'typed_call'

module IcAgent
  # Only package-owned descriptors are loadable. No remote DID resolution.
  class Interface
    SOURCES = %w[ICRC-1 ICRC-2 ICRC-3 ICRC-7 ICRC-37 cycles-ledger governance governance-legacy ledger ic].freeze

    SCHEMAS = {}
    SCHEMA_LOCK = Mutex.new
    SIGNATURES = {}.compare_by_identity
    private_constant :SCHEMAS, :SCHEMA_LOCK, :SIGNATURES

    def initialize(name, options: nil)
      @options = TypedCall.validate(options)
      raise ArgumentError, 'Unknown interface' unless SOURCES.include?(name)

      schema = SCHEMA_LOCK.synchronize do
        SCHEMAS[name] ||= JSON.parse(File.read(File.join(__dir__, 'interfaces', "#{name}.json")), freeze: true)
      end
      @definitions = schema.fetch('types')
      @methods = schema.fetch('methods')
    end

    def query_names
      @methods.select { |_, definition| definition.last }.keys
    end

    def signature(name)
      op, args, results = cached_signature(name)
      [op, args.dup, results.dup]
    end

    def cached_signature(name)
      # Only package-owned descriptor objects can become keys.
      descriptor = @methods.fetch(name.to_s)
      hit = SCHEMA_LOCK.synchronize { SIGNATURES[descriptor] }
      return hit if hit

      _, args, returns, query = descriptor
      refs = {}
      signature = [query ? :query_raw : :update_raw, args.map { |a| build(a, refs) }, returns.map { |r| build(r, refs) }]
      Ractor.make_shareable(signature)
      SCHEMA_LOCK.synchronize { SIGNATURES[descriptor] ||= signature }
    end

    private :cached_signature

    def invoke(agent, id, name, *values, route: id, read_only: false)
      operation, types, returns = cached_signature(name)
      raise ArgumentError, 'Unexpected argument count' unless values.length == types.length
      raise ProtocolError, 'Expected query method' if read_only && operation != :query_raw

      args = types.zip(values).map { |type, value| { type: type, value: value } }
      result = TypedCall.invoke(agent, operation, id, name.to_s, args, returns, route, @options)
      raise ProtocolError, 'Unexpected response shape' unless result.is_a?(Array) && result.size == returns.size

      items = result.map { |item| item.fetch('value') }
      items.length <= 1 ? items.first : items
    end

    private

    def build(node, refs)
      types = Candid::BaseTypes
      return types.public_send(node) if Candid::SINGLE_TYPES.include?(node)

      kind, value, results, query = node
      case kind
      when 'ref'
        if refs.key?(value)
          refs[value] ||= types.rec
          return refs[value]
        end
        refs[value] = nil
        concrete = build(@definitions.fetch(value), refs)
        refs[value]&.fill(concrete)
        refs[value] = concrete
      when 'vec', 'opt' then types.public_send(kind, build(value, refs))
      when 'record', 'variant'
        fields = value.transform_values { |field| build(field, refs) }
        if kind == 'record' && !fields.empty? && fields.size.times.all? { |i| fields.key?("_#{i}_") }
          types.tuple(*Array.new(fields.size) { |i| fields.fetch("_#{i}_") })
        else
          types.public_send(kind, fields)
        end
      when 'func'
        types.func(value.map { |a| build(a, refs) }, results.map { |r| build(r, refs) }, query ? ['query'] : [])
      else raise ValueError, 'Unsupported interface type'
      end
    end
  end
end
