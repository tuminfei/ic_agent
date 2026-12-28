# frozen_string_literal: true

require_relative 'syntax'

module IcAgent
  module Ast
    # Resolve naked aliases first. A cycle through a constructor is legal,
    # a cycle containing only aliases has no type to bind.
    class Resolver
      attr_reader :service, :fields

      def initialize(document)
        @source = document.source
        @definitions = {}
        @targets = {}
        @fields = {}.compare_by_identity
        unique(document.definitions)
        document.definitions.each { |item| @definitions[item.value] = item.children.first }
        document.definitions.each { |item| validate(item.children.first) }
        return unless document.actor

        validate(document.actor)
        @service = target(document.actor.children.last)
        error(@service, 'expected service') unless @service.kind == :service
      end

      def target(node)
        path = {}
        while node.kind == :ref
          name = node.value
          if @targets.key?(name)
            node = @targets.fetch(name)
            break
          end
          error(node, 'cyclic type alias') if path.key?(name)
          path[name] = true
          node = @definitions.fetch(name) { error(node, 'undefined type') }
        end
        path.each_key { |name| @targets[name] = node }
        node
      end

      def error(node, message)
        raise ParseError.new(@source, node.start, message, :semantic)
      end

      private

      def unique(items)
        seen = {}
        items.each do |item|
          next if item.value.nil?
          error(item, "duplicate #{item.kind}") if seen[item.value]
          seen[item.value] = true
        end
      end

      def validate(node)
        case node.kind
        when :ref
          target(node)
        when :service, :arguments
          unique(node.children)
        when :method
          error(node, 'expected function') unless target(node.children.first).kind == :func
        when :func
          error(node, 'oneway method has results') if node.value == 'oneway' && !node.children.last.children.empty?
        when :record, :variant
          number_fields(node)
        end
        node.children.each { |child| validate(child) }
      end

      def number_fields(node)
        names = node.children.filter_map { |field| field.value if field.value.is_a?(String) }.to_h { |s| [s, true] }
        next_id = 0
        seen = {}
        node.children.each do |field|
          label = field.value
          id = label.is_a?(String) ? Utils.idl_hash(label) : label || next_id
          error(field, 'field ID overflow') if id >= 2**32
          error(field, 'duplicate field ID') if seen[id]
          seen[id] = true
          next_id = id + 1
          key = label
          unless label.is_a?(String)
            key = "_#{id}_"
            key = "_0x#{id.to_s(16)}_" if names[key]
            error(field, 'ambiguous Ruby field key') if names[key]
          end
          @fields[field] = [key.freeze, id].freeze
        end
      end
    end
  end
end
