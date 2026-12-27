# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Candid do
  it 'uses UTF-8 byte counts and bounded binary strings' do
    bytes = described_class.encode_bytes([{ type: described_class::BaseTypes.text, value: '测试' }])
    expect(bytes.unpack1('H*')).to eq('4449444c00017106e6b58be8af95')
    expect(described_class.decode_bytes(bytes).first['value']).to eq('测试')
    expect { described_class.decode_bytes(bytes.chop) }.to raise_error(ArgumentError)
    expect { described_class.decode_bytes(bytes + 'x') }.to raise_error(IcAgent::ValueError)
  end

  it 'distinguishes unsigned and signed variable-length integer boundaries' do
    { nat: [64, 127, 128, 2**120], int: [-129, -64, 64, 127, -2**110] }.each do |type, values|
      values.each do |value|
        bytes = described_class.encode_bytes([{ type: described_class::BaseTypes.public_send(type), value: value }])
        expect(described_class.decode_bytes(bytes).first['value']).to eq(value)
      end
    end
    expect(described_class.decode('4449444c00017d7f').first['value']).to eq(127)
  end

  it 'rejects invalid references, malformed text, and overlong inputs' do
    %w[4449444c000100 4449444c00017101ff 4449444c0001zz 4449444c0].each do |hex|
      expect { described_class.decode(hex) }.to raise_error(IcAgent::ValueError)
    end
    expect { described_class.decode('4449444c00017d' + '80' * 1025) }.to raise_error(IcAgent::ValueError)
  end
end

RSpec.describe 'Candid record projection' do
  it 'maps named fields and skips unknown fields by wire type' do
    types = IcAgent::Candid::BaseTypes
    wire = types.record('a' => types.nat, 'b' => types.text)
    view = types.record('b' => types.text, 'c' => types.opt(types.nat))
    encoded = IcAgent::Candid.encode([{ type: wire, value: { 'a' => 127, 'b' => 'value' } }])
    expect(IcAgent::Candid.decode(encoded, view).first['value']).to eq('b' => 'value', 'c' => [])
  end
end

RSpec.describe 'Candid reference types' do
  it 'rejects dangling function arguments, unknown annotations and non-function service methods' do
    %w[016a0101000000 016a0000010400 01690101617d00].each do |hex|
      expect { IcAgent::Candid.decode('4449444c' + hex) }.to raise_error(IcAgent::ValueError)
    end
  end

  it 'round trips composite query references with UTF-8 method names' do
    types = IcAgent::Candid::BaseTypes
    func = types.func([types.nat], [types.bool], ['composite_query'])
    value = ['2vxsx-fae', '读取']
    wire = IcAgent::Candid.encode([{ type: func, value: value }])
    expect(IcAgent::Candid.decode(wire).first['value']).to eq(value)
  end
end
