# frozen_string_literal: true

require 'zlib'

module IcAgent
  # Structural preflight only. The replica performs full Wasm validation.
  class Wasm
    LIMIT = 100 << 20
    private_constant :LIMIT

    def self.check(io)
      compressed = io.read(3) == [31, 139, 8].pack('C*')
      io.rewind
      stream = compressed ? Zlib::GzipReader.new(io) : io
      new(stream).check
      return unless compressed

      raise ArgumentError, 'Trailing gzip data' if stream.unused || !io.eof?
    ensure
      stream.finish if compressed && stream
    end

    def initialize(io)
      @io = io
      @offset = 0
      @scratch = String.new(encoding: Encoding::BINARY)
    end

    def check
      raise ArgumentError, 'Invalid Wasm header' unless read(8) == [0, 97, 115, 109, 1, 0, 0, 0].pack('C*')

      seen = {}
      until @io.eof?
        section = read(1).ord
        raise ArgumentError, 'Invalid Wasm section' if section > 13 || (section.positive? && seen[section])

        seen[section] = true
        length = uint
        stop = @offset + length
        limit = { 2 => 200, 7 => 1100 }[section]
        if limit
          count = uint
          raise ArgumentError, 'Invalid Wasm import/export count' if count > limit || stop - @offset < count
        end
        read([stop - @offset, 65_536].min) while @offset < stop
      end
    end

    private

    def read(size)
      @offset += size
      raise ArgumentError, 'Wasm exceeds 100 MiB' if @offset > LIMIT

      bytes = @io.read(size, @scratch)
      raise ArgumentError, 'Truncated Wasm' unless bytes && bytes.bytesize == size

      bytes
    end

    def uint
      number = 0
      5.times do |i|
        byte = read(1).ord
        raise ArgumentError, 'Invalid Wasm uint32' if i == 4 && byte >= 16

        number |= (byte & 127) << (7 * i)
        return number if byte < 128
      end
    end
  end
  private_constant :Wasm
end
