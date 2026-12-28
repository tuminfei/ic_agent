# frozen_string_literal: true

require_relative 'resolver'

module IcAgent
  module Ast
    # A compiler belongs to one document. Only a back edge requires a
    # RecClass, so ordinary aliases preserve their concrete Ruby type.
    class Compiler
      Types = Candid::BaseTypes

      def self.compile(source)
        new(Resolver.new(Syntax.new(source).parse)).methods_table
      end

      def initialize(resolver)
        @resolver = resolver
        @done = {}.compare_by_identity
        @building = {}.compare_by_identity
        @costs = {}.compare_by_identity
        @stack = []
      end

      def methods_table
        service = @resolver.service
        raise ValueError, 'Missing DID service' unless service

        service.children.to_h do |method|
          signature = @resolver.target(method.children.first)
          args, results = signature.children.map { |list| arguments(list) }
          [method.value, [args, results, signature.value].freeze]
        end.freeze
      end

      private

      def arguments(list)
        list.children.map { |arg| build(arg.children.first) }.freeze
      end

      def build(node)
        node = @resolver.target(node)
        if @building.key?(node)
          account(node, 1, 1)
          return @building[node] ||= Types.rec
        end
        unless @done.key?(node)
          @resolver.error(node, 'type depth limit') if @stack.size >= Syntax::MAX_DEPTH
          @building[node] = nil
          @stack << [1, 1]
          type = construct(node)
          @costs[node] = @stack.pop
          placeholder = @building.delete(node)
          placeholder&.fill(type)
          @done[node] = placeholder || type
        end
        account(node, *@costs[node])
        @done.fetch(node)
      end

      # Type names in the legacy codec expand shared subtrees. Bound their
      # logical size even when a previously compiled alias is reused.
      def account(node, depth, size)
        return if @stack.empty?

        parent = @stack.last
        parent[0] = [parent[0], depth + 1].max
        parent[1] += size
        @resolver.error(node, 'type depth limit') if parent[0] > Syntax::MAX_DEPTH
        @resolver.error(node, 'expanded type limit') if parent[1] > 250_000
      end

      def construct(node)
        case node.kind
        when :primitive
          node.value == 'blob' ? Types.vec(Types.nat8) : Types.public_send(node.value)
        when :opt, :vec
          Types.public_send(node.kind, build(node.children.first))
        when :record, :variant
          fields(node)
        when :func
          args, results = node.children.map { |list| arguments(list) }
          Types.func(args, results, Array(node.value))
        when :service
          Types.service(node.children.to_h { |m| [m.value, build(m.children.first)] })
        end
      end

      def fields(node)
        types = {}
        ids = {}
        node.children.each do |field|
          key, id = @resolver.fields.fetch(field)
          types[key] = build(field.children.first)
          ids[key] = id
        end
        klass = node.kind == :record ? Candid::RecordClass : Candid::VariantClass
        klass.new(types, ids.freeze)
      end
    end
  end
end
