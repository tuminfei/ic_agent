# frozen_string_literal: true

require_relative 'resolver'
require_relative 'nodes'

module IcAgent
  module Ast
    # Read-only projection for pre-existing Parser and Writer consumers.
    # Actor compilation uses Syntax directly, without constructing these views.
    class Parser
      View = Data.define(:title, :text_value, :elements) do
        def to_array
          # The former grammar projected the key alone for a record field.
          children = title == :base_type_child ? elements.take(1) : elements
          [title, *children.map(&:to_array)]
        end

        def to_s
          children = elements.map(&:to_s).join("\n")
          case title
          when :type_declaration then text_value
          when :ic_service_methods, :ic_service_method_name then "#{title.to_s.upcase} #{children}"
          else children
          end
        end

        def source_content
          text_value.strip
        end

        def to_obj
          elements.to_h { |item| [item.title.to_s, item.text_value.delete("\n")] }
        end
      end

      class Declaration < View
        def type_param_name
          elements.first.text_value
        end

        def type_param_content
          elements.last.source_content.delete("\n").gsub(';}', '}')
        end

        def type_root_opt_code
          body = elements.last
          body.title == :base_type_other ? body.text_value : body.title.to_s.delete_prefix('base_type_')
        end

        def type_child_items
          return [] unless %w[record variant].include?(type_root_opt_code)
          elements.last.elements.first.elements
        end

        def type_child_item_keys
          type_child_items.map { |field| field.elements.first.text_value }
        end

        def type_refer_items
          refs = []
          queue = [elements.last]
          until queue.empty?
            item = queue.pop
            refs << item.text_value if item.title == :base_type_other
            queue.concat(item.elements.reverse)
          end
          refs.uniq
        end

        def to_obj
          { 'type_param_name' => type_param_name, 'type_root_opt_code' => type_root_opt_code,
            'type_child_item_keys' => type_child_item_keys, 'type_child_item_values' => type_refer_items }
        end
      end

      attr_reader :tree, :ic_service, :ic_service_methods, :ic_types

      def parse(data, _return_type = :string)
        @tree = @ic_service = @ic_service_methods = @ic_types = nil
        document = Syntax.new(data).parse
        @source = document.source
        @ic_types = document.definitions.map { |item| declaration(item) }.freeze
        if document.actor
          resolver = Resolver.new(document)
          methods = resolver.service.children.map { |item| method_view(item, resolver.target(item.children.first)) }
          @ic_service_methods = view(:ic_service_methods, text(resolver.service), methods)
          @ic_service = view(:ic_service, text(document.actor), [@ic_service_methods])
        end
        @tree = view(:did_file, @source, [*@ic_types, @ic_service].compact)
      end

      def ic_types_obj
        ic_types.map(&:to_obj)
      end

      def ic_type_name(item)
        item.type_param_name
      end

      def ic_type_names
        ic_types.map(&:type_param_name)
      end

      def ic_type_by_name(name)
        ic_types.find { |item| item.type_param_name == name }
      end

      private

      def view(title, value, children = [])
        View.new(title, value.freeze, children.freeze)
      end

      def text(item)
        @source.byteslice(item.start...item.finish)
      end

      def declaration(item)
        finish = item.finish
        finish += 1 while @source.getbyte(finish) == 10
        children = [view(:type_name, item.value), type_view(item.children.first)]
        Declaration.new(:type_declaration, @source.byteslice(item.start...finish).freeze, children.freeze)
      end

      def type_view(item)
        kind = { primitive: :single, ref: :other }.fetch(item.kind, item.kind)
        children = item.children.map { |child| type_view(child) }
        if item.kind == :field
          key = item.value || text(item.children.first)
          children.unshift(view(:base_type_key, key.to_s))
          kind = :child
        elsif %i[record variant].include?(item.kind)
          # This historical title is part of Writer's array format.
          children = [view(:ic_service_method_query, text(item), children)]
        end
        view(:"base_type_#{kind}", text(item), children)
      end

      def method_view(item, signature)
        args, results = signature.children.map { |list| text(list)[1...-1] }
        view(:ic_service_item, text(item), [
          view(:ic_service_method_name, item.value), view(:ic_service_method_params, args),
          view(:ic_service_method_return, results), view(:ic_service_method_query, signature.value.to_s)
        ])
      end
    end
  end
end
