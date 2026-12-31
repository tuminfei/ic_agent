# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Compiled schema isolation' do
  it 'shares only frozen descriptions and keeps method bodies local' do
    build = ->(t) { IcAgent::Canister.new(nil, 'aaaaa-aa', "service : { echo: (#{t}) -> (#{t}) query }") }
    tables = 8.times.map { Thread.new { build.call('nat').instance_variable_get(:@service) } }.map(&:value)
    expect(tables.map(&:object_id).uniq.size).to eq(1)
    expect(tables.first).not_to equal(build.call('text').instance_variable_get(:@service))
    expect { tables.first['echo'].first.clear }.to raise_error(FrozenError)
    34.times { |i| build.call("record { n#{i}: nat }") }
    expect(build.call('nat').instance_variable_get(:@service)).not_to equal(tables.first)
  end

  it 'does not allow an adapter to poison a later ledger call' do
    args = IcAgent::Interface.new('ICRC-1').signature(:icrc1_transfer)[1]
    expect { args.first.fields.clear }.to raise_error(FrozenError)
    expect(IcAgent::Interface.new('ICRC-1').signature(:icrc1_transfer)[1].first.fields).to have_key('amount')
  end
end

RSpec.describe 'Bounded Candid integer decoding' do
  it 'agrees with LEB128 for both signs at every byte boundary and rejects oversized integers' do
    [0, 1, 2, 8, 64, 1023].each do |i|
      base = 1 << (i * 7 + 5)
      [base - 1, base, base + 1].each do |number|
        input = LEB128.encode_unsigned(number).string
        expect(IcAgent::Candid.leb128u_decode(IcAgent::Candid::Pipe.new(input, binary: true))).to eq(number)
        [number, -number].each do |n|
          input = LEB128.encode_signed(n).string
          expect(IcAgent::Candid.leb128i_decode(IcAgent::Candid::Pipe.new(input, binary: true))).to eq(n)
        end
      end
    end
    invalid = IcAgent::Candid::Pipe.new("\x80".b * 1024 + "\x00", binary: true)
    expect { IcAgent::Candid.leb128i_decode(invalid) }.to raise_error(IcAgent::ValueError)
  end
end

RSpec.describe 'Candid blob IO' do
  it 'writes equivalent binary bytes and reports short writes without retry' do
    [0, 127, 128, 1 << 20].each do |size|
      value = "\xff".b * size
      io = StringIO.new(''.b)
      written = IcAgent::Candid.write_blob(io, value)
      expect(written).to eq(io.string.bytesize)
      expect(io.string).to eq(IcAgent::Candid.encode_bytes([{ type: IcAgent::Candid::BaseTypes.blob, value: value }]))
    end
    sink = double('short write')
    expect(sink).to receive(:write).once.and_return(0)
    expect { IcAgent::Candid.write_blob(sink, 'x'.b) }.to raise_error(IOError)
    expect { IcAgent::Candid.write_blob(sink, 'text') }.to raise_error(IcAgent::TypeError)
  end
end
