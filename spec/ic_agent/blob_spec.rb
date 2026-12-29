# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Explicit binary Candid view' do
  let(:t) { IcAgent::Candid::BaseTypes }
  let(:codec) { IcAgent::Candid }

  it 'uses the Go and Rust vec nat8 fixture without changing the default view' do
    wire = '4449444c016d7b0100030080ff'
    data = [0, 128, 255].pack('C*')
    expect(codec.encode([{ type: t.blob, value: data }])).to eq(wire)
    expect(codec.decode(wire).first['value']).to eq(data.bytes)
    expect(codec.decode(wire, t.blob).first['value']).to eq(data)
    expect { codec.decode(wire[0...-2], t.blob) }.to raise_error(ArgumentError)
    expect { codec.decode(wire.sub('6d7b', '6d7a'), t.blob) }.to raise_error(IcAgent::ValueError)
    expect { codec.encode([{ type: t.blob, value: 'text' }]) }.to raise_error(IcAgent::TypeError)
  end

  it 'counts nested bytes per decode, including the exact boundary and empty blobs' do
    type = t.vec(t.blob)
    values = [''.b, 'a'.b, 'b'.b]
    wire = codec.encode_bytes([{ type: type, value: values }])
    expect { codec.decode_bytes(wire, type, blob_limit: 1) }.to raise_error(IcAgent::ValueError, /blob limit/)
    expect(codec.decode_bytes(wire, type, blob_limit: 2).first['value']).to eq(values)
    expect { codec.decode_bytes(wire, type, blob_limit: -1) }.to raise_error(ArgumentError)
  end

  it 'keeps ordinary vector limits independent from binary data' do
    value = 'x'.b * 1_048_576
    wire = codec.encode_bytes([{ type: t.blob, value: value }])
    expect { codec.decode_bytes(wire) }.to raise_error(IcAgent::ValueError, /collection limit/)
    expect(codec.decode_bytes(wire, t.blob).first['value']).to eq(value)
  end
end
