# frozen_string_literal: true

require 'stringio'

RSpec.describe IcAgent.const_get(:Wasm) do
  { 2 => 200, 7 => 1100 }.each do |section, limit|
    [false, true].each do |gzip|
      [limit - 1, limit, limit + 1].each do |count|
        it "checks section #{section}, count #{count}, gzip #{gzip}" do
          leb = ->(n) { [128 | (n & 127), n >> 7].pack('CC') }
          body = leb[count] + ("\0" * count)
          bytes = "\0asm\1\0\0\0".b + section.chr + leb[body.bytesize] + body
          io = StringIO.new(gzip ? Zlib.gzip(bytes) : bytes)
          if count > limit
            expect { described_class.check(io) }.to raise_error(ArgumentError, /count/)
          else
            expect { described_class.check(io) }.not_to raise_error
          end
        end
      end
    end
  end
end
