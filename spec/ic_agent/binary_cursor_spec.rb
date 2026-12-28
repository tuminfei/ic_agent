# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Candid do
  let(:t) { described_class::BaseTypes }

  it 'writes binary directly and leaves frozen input untouched' do
    value = "中文\0é".freeze
    fields = [{ type: t.text, value: value }]
    expect(described_class).not_to receive(:encode)
    expect(described_class).not_to receive(:decode)
    bytes = described_class.encode_bytes(fields).freeze
    expect(bytes.encoding).to eq(Encoding::BINARY)
    expect(bytes.unpack1('H*')).to eq('4449444c00017109e4b8ade6968700c3a9')
    expect(described_class.decode_bytes(bytes).first['value']).to eq(value)
    expect(value.encoding).to eq(Encoding::UTF_8)
  end

  it 'retains the hex cursor contract and rejects out of bounds reads without advancing' do
    pipe = described_class::Pipe.new('0180ff')
    expect(described_class.safe_read_byte(pipe)).to eq('01')
    expect(pipe.buffer).to eq('80ff')
    expect { pipe.read(-1) }.to raise_error(IcAgent::ValueError)
    expect { described_class.safe_read(pipe, 3) }.to raise_error(ArgumentError)
    expect(described_class.safe_read(pipe, 2)).to eq('80ff')
    expect { described_class.safe_read_byte(pipe) }.to raise_error(ArgumentError)
    expect(described_class.unicode_to_hex("é")).to eq('c3a9')
    expect(described_class.leb128_string_hex(128)).to eq('8001')
  end

  it 'preserves the original casing and incomplete tail of a legacy hex cursor' do
    pipe = described_class::Pipe.new('FFABf')
    expect(pipe.length).to eq(2)
    expect(described_class.safe_read_byte(pipe)).to eq('FF')
    expect(pipe.buffer).to eq('ABf')
    expect(described_class.safe_read(pipe, 1)).to eq('AB')
    expect(pipe).to be_end
    expect(pipe.buffer).to eq('f')
    expect { described_class.decode('FFABf') }.to raise_error(IcAgent::ValueError)
  end

  it 'allows 128 recursive option levels and rejects the next in both entry points' do
    # Type 0 is opt 0. Each present flag descends once, the final absent flag terminates it.
    prefix = '4449444c016e000100'
    message = prefix + '01' * 127 + '00'
    deeper = prefix + '01' * 128 + '00'
    expected = 127.times.reduce([]) { |value, _| [value] }
    expect(described_class.decode(message).first['value']).to eq(expected)
    expect(described_class.decode_bytes([message].pack('H*')).first['value']).to eq(expected)
    expect { described_class.decode(deeper) }.to raise_error(IcAgent::ValueError, /nesting limit/)
    expect { described_class.decode_bytes([deeper].pack('H*')) }.to raise_error(IcAgent::ValueError, /nesting limit/)
  end

  it 'rejects truncation at every byte boundary and oversized inputs' do
    fields = [{ type: t.vec(t.opt(t.text)), value: [[], ['测试']] }]
    bytes = described_class.encode_bytes(fields)
    bytes.bytesize.times do |i|
      expect { described_class.decode_bytes(bytes.byteslice(0, i)) }.to raise_error(i < 2 ? IcAgent::ValueError : ArgumentError)
    end
    expect { described_class.decode_bytes('x' * (16 * 1024 * 1024 + 1)) }.to raise_error(IcAgent::ValueError)
    expect { described_class.decode('x' * (32 * 1024 * 1024 + 2)) }.to raise_error(IcAgent::ValueError)
  end

  it 'validates nested element types and field IDs without needing a first value' do
    [[t.variant('x' => t.nat), t.variant('x' => t.text)],
     [t.record('x' => t.nat), t.record('y' => t.text)]].each do |wire, expected|
      bytes = described_class.encode_bytes([{ type: t.vec(wire), value: [] }])
      expect { described_class.decode_bytes(bytes, t.vec(expected)) }.to raise_error(IcAgent::ValueError)
    end
    %w[016c0180808080107f00 000167 016e0100 016d0100].each do |hex|
      expect { described_class.decode('4449444C' + hex) }.to raise_error(IcAgent::ValueError)
    end
  end

  it 'rejects primitive and named records presented as tuples' do
    [t.nat, t.record('id' => t.nat)].zip([1, { 'id' => 1 }]).each do |type, value|
      wire = described_class.encode_bytes([{ type: type, value: value }])
      expect { described_class.decode_bytes(wire, t.tuple(t.nat)) }.to raise_error(IcAgent::ValueError)
    end
  end

  it 'keeps tuple and variant projection errors explicit' do
    bytes = described_class.encode_bytes([{ type: t.tuple(t.nat, t.text), value: [1, 'ok'] }])
    expect { described_class.decode_bytes(bytes, t.tuple(t.nat)) }.to raise_error(IcAgent::ValueError)
    wire = described_class.encode_bytes([{ type: t.variant('x' => t.null), value: { 'x' => nil } }])
    expect { described_class.decode_bytes(wire, t.variant('y' => t.null)) }.to raise_error(IcAgent::ValueError)
  end
end
