# frozen_string_literal: true

require_relative 'lexer'
require_relative '../candid'

module IcAgent
  module Ast
    # Children stay in source order until validation. A reference is a name,
    # never a copy of its target. All offsets are half-open UTF-8 byte ranges.
    class Syntax
      Node = Data.define(:kind, :value, :children, :start, :finish)
      Document = Data.define(:source, :definitions, :actor)
      MODES = %w[query composite_query oneway].freeze
      KEYWORDS = (%w[type import service func record variant opt vec blob null principal true false] + MODES).freeze
      MAX_DEPTH = 96

      def initialize(source)
        @lexer = Lexer.new(source)
        @token = @lexer.next_token
        @depth = 0
      end

      def parse
        definitions = []
        while at?('type') || at?('import')
          error('imports are unsupported') if at?('import')
          start = advance.start
          name = identifier
          expect('=')
          body = type
          expect(';') unless at?('service')
          definitions << node(:definition, start, name, [body])
        end
        actor = parse_actor if at?('service')
        accept(';') if actor
        error('expected end of document') unless @token.kind == :eof
        Document.new(@lexer.source, definitions.freeze, actor)
      end

      private

      def error(message)
        raise ParseError.new(@lexer.source, @token.start, message)
      end

      def advance
        previous = @token
        @finish = previous.finish
        @token = @ahead || @lexer.next_token
        @ahead = nil
        previous
      end

      def at?(value)
        %i[word symbol].include?(@token.kind) && @token.value == value
      end

      def accept(value)
        advance if at?(value)
      end

      def expect(value)
        accept(value) || error("expected #{value}")
      end

      def identifier
        error('expected identifier') unless @token.kind == :word && !KEYWORDS.include?(@token.value)
        advance.value
      end

      def name
        @token.kind == :string ? advance.value : identifier
      end

      def labelled?
        return false unless %i[word string number].include?(@token.kind)

        @ahead ||= @lexer.next_token
        @ahead.kind == :symbol && @ahead.value == ':'
      end

      def node(kind, start, value = nil, children = [])
        Node.new(kind, value, children.freeze, start, @finish)
      end

      def list(open, separator, close)
        expect(open)
        items = []
        until at?(close)
          items << yield
          break unless accept(separator)
        end
        expect(close)
        items
      end

      def parse_actor
        start = advance.start
        id = identifier unless at?(':')
        expect(':')
        args = []
        if at?('(')
          args << arguments
          expect('->')
        end
        body = at?('{') ? service(@token.start) : reference
        node(:actor, start, id, args << body)
      end

      def reference
        node(:ref, @token.start, identifier)
      end

      def service(start)
        methods = list('{', ';', '}') do
          pos = @token.start
          id = name
          expect(':')
          signature = at?('(') ? function(@token.start) : reference
          node(:method, pos, id, [signature])
        end
        node(:service, start, nil, methods)
      end

      def function(start)
        args = arguments
        expect('->')
        results = arguments
        mode = advance.value if @token.kind == :word && MODES.include?(@token.value)
        node(:func, start, mode, [args, results])
      end

      def arguments
        start = @token.start
        args = list('(', ',', ')') do
          pos = @token.start
          label = nil
          if labelled?
            label = name
            expect(':')
          end
          node(:argument, pos, label, [type])
        end
        node(:arguments, start, nil, args)
      end

      def type
        @depth += 1
        error('nesting limit') if @depth > MAX_DEPTH
        start = @token.start
        error('expected type') unless @token.kind == :word
        case @token.value
        when 'opt', 'vec'
          node(advance.value.to_sym, start, nil, [type])
        when 'record', 'variant'
          kind = advance.value.to_sym
          node(kind, start, nil, list('{', ';', '}') { field(kind) })
        when 'func'
          advance
          function(start)
        when 'service'
          advance
          service(start)
        when 'blob', *Candid::SINGLE_TYPES
          node(:primitive, start, advance.value)
        else
          reference
        end
      ensure
        @depth -= 1
      end

      def field(kind)
        start = @token.start
        if kind == :record && !labelled?
          return node(:field, start, nil, [type])
        end

        # The shipped NFT DID uses the bare field "principal: principal".
        label = if @token.kind == :number
                  number
                elsif at?('principal') && labelled?
                  advance.value
                else
                  name
                end
        payload = accept(':') ? type : node(:primitive, @finish, 'null')
        node(:field, start, label, [payload])
      end

      def number
        raw = advance.value.delete('_').downcase
        radix = raw.start_with?('0x') ? 16 : 10
        digits = raw.delete_prefix('0x').sub(/\A0+/, '')
        error('field ID overflow') if digits.size > 10
        digits.to_i(radix)
      end
    end
  end
end
