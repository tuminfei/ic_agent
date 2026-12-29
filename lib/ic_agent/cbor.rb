# frozen_string_literal: true

module IcAgent
  # RFC 8949 subset with definite lengths and streaming maps for IC envelopes and tagged responses.
  # Keep binary strings distinct from UTF-8 text even when both are ASCII.
  module CBOR
    Tagged = Struct.new(:tag, :value)
    class MalformedFormatError < StandardError; end

    FORMATS = %w[C n N Q>].freeze
    MAX_DEPTH = 128

    def self.header(type, n)
      base = type << 5
      return (base + n).chr if n < 24

      index = [8, 16, 32, 64].index { |bits| n.bit_length <= bits }
      raise RangeError, 'CBOR integer overflow' unless index

      [base + 24 + index, n].pack("C#{FORMATS[index]}")
    end

    def self.encode(value, depth = 0)
      raise ArgumentError, 'CBOR nesting limit' if depth > MAX_DEPTH

      case value
      when Integer then value.negative? ? header(1, -1 - value) : header(0, value)
      when Symbol then encode(value.to_s, depth)
      when String
        binary = value.encoding == Encoding::BINARY
        text = binary ? value : value.encode(Encoding::UTF_8)
        raise ArgumentError, 'Invalid CBOR text' unless text.valid_encoding?

        header(binary ? 2 : 3, text.bytesize) + text.b
      when Array
        value.each_with_object(header(4, value.size)) { |item, out| out << encode(item, depth + 1) }
      when Hash
        keys = {}
        value.each_with_object(header(5, value.size)) do |(key, item), out|
          encoded_key = encode(key, depth + 1)
          raise ArgumentError, 'Duplicate CBOR map key' if keys.key?(encoded_key)

          keys[encoded_key] = true
          out << encoded_key << encode(item, depth + 1)
        end
      when Tagged
        raise ArgumentError, 'Invalid CBOR tag' unless value.tag.is_a?(Integer) && value.tag >= 0

        header(6, value.tag) + encode(value.value, depth + 1)
      when true then "\xf5".b
      when false then "\xf4".b
      when nil then "\xf6".b
      else raise ArgumentError, 'Unsupported CBOR type'
      end
    end

    def self.decode(bytes, max_items: nil)
      unless max_items.nil? || (max_items.is_a?(Integer) && max_items >= 0)
        raise ArgumentError, 'Expected nonnegative CBOR item budget'
      end

      Decoder.new(bytes, max_items).decode
    end

    class Decoder
      def initialize(bytes, max_items)
        @remaining = max_items
        @bytes = bytes.b
        @offset = 0
      end

      def decode
        result = read(0)
        raise MalformedFormatError, 'Trailing CBOR data' unless @offset == @bytes.bytesize

        result
      end

      private

      def take(size)
        raise MalformedFormatError, 'Truncated CBOR' if size > @bytes.bytesize - @offset

        @bytes.byteslice(@offset, size).tap { @offset += size }
      end

      def read(depth)
        raise MalformedFormatError, 'CBOR nesting limit' if depth > MAX_DEPTH

        raise MalformedFormatError, 'CBOR item budget exceeded' if @remaining == 0

        @remaining -= 1 if @remaining
        byte = take(1).ord
        return false if byte == 244
        return true if byte == 245
        return nil if byte == 246

        # v3 queries and v4 synchronous calls may use streaming response maps.
        if byte == 0xbf
          map = {}
          until @bytes.getbyte(@offset) == 0xff
            key = read(depth + 1)
            raise MalformedFormatError, 'Duplicate map key' if map.key?(key)

            map[key] = read(depth + 1)
          end
          take(1)
          return map
        end

        type, n = byte.divmod(32)
        raise MalformedFormatError, 'Unsupported CBOR item' if type == 7 || n > 27

        n = take(1 << (n - 24)).unpack1(FORMATS[n - 24]) if n >= 24
        case type
        when 0 then n
        when 1 then -1 - n
        when 2 then take(n)
        when 3
          text = take(n).force_encoding(Encoding::UTF_8)
          raise MalformedFormatError, 'Invalid CBOR text' unless text.valid_encoding?

          text
        when 4
          raise MalformedFormatError, 'Truncated array' if n > @bytes.bytesize - @offset

          raise MalformedFormatError, 'CBOR item budget exceeded' if @remaining && n > @remaining

          Array.new(n) { read(depth + 1) }
        when 5
          map = {}
          n.times do
            key = read(depth + 1)
            raise MalformedFormatError, 'Duplicate map key' if map.key?(key)

            map[key] = read(depth + 1)
          end
          map
        when 6 then Tagged.new(n, read(depth + 1))
        end
      end
    end
    private_constant :Decoder
  end
end
