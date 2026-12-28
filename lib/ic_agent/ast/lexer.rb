# frozen_string_literal: true

require 'strscan'
require_relative '../errors'

module IcAgent
  module Ast
    class ParseError < ValueError
      attr_reader :stage, :offset, :line, :column

      def initialize(source, offset, message, stage = :syntax)
        @stage = stage
        @offset = offset
        prefix = source.byteslice(0, offset)
        @line = prefix.count("\n") + 1
        @column = prefix.length - (prefix.rindex("\n") || -1)
        super("DID #{stage} error at #{@line}:#{@column} (byte #{offset}): #{message}")
      end
    end

    class Lexer
      Token = Data.define(:kind, :value, :start, :finish)
      LIMIT = 4 * 1024 * 1024
      ESCAPES = { 'n' => "\n", 'r' => "\r", 't' => "\t", '"' => '"', "'" => "'", '\\' => '\\' }.freeze
      attr_reader :source

      def initialize(input)
        raise ValueError, 'Expected DID string' unless input.is_a?(String)
        raise ValueError, 'DID input limit' if input.bytesize > LIMIT

        @source = input.dup.force_encoding(Encoding::UTF_8).freeze
        raise ValueError, 'Invalid DID UTF-8' unless source.valid_encoding?

        @scan = StringScanner.new(source)
        @remaining = 250_000
      end

      def next_token
        skip_trivia
        start = @scan.pos
        error('token limit') if (@remaining -= 1).negative?
        kind, value = if @scan.eos?
                        [:eof, nil]
                      elsif @scan.scan(/[a-zA-Z_][a-zA-Z_0-9]*/)
                        [:word, @scan.matched]
                      elsif @scan.scan(/0[xX][\da-fA-F][\da-fA-F_]*|\d[\d_]*/)
                        [:number, @scan.matched]
                      elsif @scan.scan(/->|[{}():;,=]/)
                        [:symbol, @scan.matched]
                      elsif @scan.skip(/"/)
                        [:string, string]
                      else
                        error('unexpected character')
                      end
        Token.new(kind, value.freeze, start, @scan.pos)
      end

      private

      def error(message)
        raise ParseError.new(source, @scan.pos, message, :lexical)
      end

      def skip_trivia
        loop do
          next if @scan.skip(%r{\s+|//[^\n]*})
          break unless @scan.skip(%r{/\*})

          depth = 1
          while depth.positive?
            error('unterminated comment') unless @scan.skip_until(%r{/\*|\*/})
            depth += @scan.matched == '/*' ? 1 : -1
          end
        end
      end

      def string
        bytes = +''.b
        until @scan.skip(/"/)
          if @scan.scan(/[^"\\\x00-\x1f]+/)
            bytes << @scan.matched.b
          elsif @scan.skip(/\\/)
            bytes << escape
          else
            error('invalid or unterminated string')
          end
        end
        bytes.force_encoding(Encoding::UTF_8)
        error('invalid UTF-8 in name') unless bytes.valid_encoding?
        bytes
      end

      def escape
        if @scan.scan(/[a-fA-F0-9]{2}/)
          @scan.matched.hex
        elsif @scan.scan(/u\{([\da-fA-F][\da-fA-F_]*)\}/)
          digits = @scan[1].delete('_').sub(/\A0+/, '')
          error('invalid Unicode escape') if digits.size > 6
          code = digits.hex
          error('invalid Unicode escape') if code > 0x10ffff || (0xd800..0xdfff).cover?(code)
          [code].pack('U').b
        else
          ESCAPES.fetch(@scan.getch) { error('invalid escape') }
        end
      end
    end
  end
end
