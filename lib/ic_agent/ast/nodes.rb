# frozen_string_literal: true

module IcAgent
  module Ast
    # Constructors retained for clients building Writer projections by hand.
    # No dependency on Treetop or the compiler's internal syntax nodes.
    module Nodes
      class StatementNode
        attr_reader :text_value, :elements

        def initialize(source, range, elements)
          @text_value = source[range]
          @elements = elements
        end

        def title
          :named_node
        end

        def to_array
          [title, *elements.map(&:to_array)]
        end

        def to_s
          "NAMED_NODE #{elements.map(&:to_s).join("\n")}"
        end
      end

      class BaseType < StatementNode
        def title
          :base_type
        end

        def to_s
          elements.map(&:to_s).join("\n")
        end
      end

      IcBaseType = BaseType
      %w[Single Record Variant Func Opt Vec Other Key Value Child].each do |suffix|
        kind = suffix.downcase.freeze
        title = :"base_type_#{kind}"
        klass = Class.new(BaseType) do
          define_method(:title) { title }
          define_method(:opt_code) { kind == 'other' ? text_value : kind }
        end
        const_set("BaseType#{suffix}", klass)
        const_set("IcBaseType#{suffix}", klass)
      end
    end
  end
end
