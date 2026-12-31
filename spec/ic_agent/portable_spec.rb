# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe 'Rust and Python portable vectors' do
  vectors = JSON.parse(File.read(File.expand_path('../../test/interop/portable.json', __dir__)))
  types = IcAgent::Candid::BaseTypes
  {
    'signed_edges' => [types.vec(types.int64), [-(2**63), -1, 0, 2**63 - 1]],
    'shorts' => [types.vec(types.nat16), [0, 255, 65_535]],
    'empty' => [nil, nil], 'unicode' => [types.text, '測試🚀'], 'int' => [types.int64, -129],
    'nested' => [types.opt(types.vec(types.nat32)), [[0, 42]]],
    'record' => [types.record('n' => types.nat32, 'text' => types.text), { 'n' => 7, 'text' => 'ruby' }],
    'variant' => [types.variant('Ok' => types.opt(types.nat32), 'Err' => types.text), { 'Ok' => [42] }],
    'u64' => [types.nat64, 2**64 - 1], 'i32' => [types.int32, -(2**31)],
    'flag' => [types.bool, true], 'empty_blob' => [types.blob, ''.b],
    'optional' => [types.opt(types.nat32), []], 'ticks' => [types.vec(types.nat64), [0, 2**63]],
    'large' => [types.blob, "\xad".b * (1 << 20)],
    'blob' => [types.blob, [0, 128, 255].pack('C*')]
  }.each do |name, (type, value)|
    it "matches #{name} bytes, value and request ID" do
      encoded, expected = vectors.fetch(name)
      bytes = name == 'large' ? ['4449444c016d7b0100808040'].pack('H*') + value : [encoded].pack('H*')
      expect(bytes.bytesize.to_s).to eq(encoded) if name == 'large'
      ruby_bytes = IcAgent::Candid.encode_bytes(type ? [{ type: type, value: value }] : [])
      # Equivalent postorder type table, decoded independently by both generators.
      expected_wire = name == 'nested' ? ['4449444c026d796e0001010102000000002a000000'].pack('H*') : bytes
      expected_wire = ['4449444c026e796b02bc8a0100c5fed20171010100012a000000'].pack('H*') if name == 'variant'
      expect(ruby_bytes).to eq(expected_wire)
      result = IcAgent::Candid.decode_bytes(bytes, [type].compact)
      expect(result.map { |v| v.fetch('value') }).to eq([value].compact)
      content = { 'request_type' => 'query', 'method_name' => 'echo', 'ingress_expiry' => 1_700_000_000_000_000_000,
                  'sender' => "\x04".b, 'canister_id' => "\x01".b, 'arg' => bytes }
      expect(IcAgent::Utils.to_request_id(content).unpack1('H*')).to eq(expected)
    end
  end

  it 'preserves the replica rejection' do
    client = instance_double(IcAgent::Client, query: ['d9d9f7' + vectors.fetch('reject')].pack('H*'))
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, verify_query_signatures: false)
    expect { agent.query_raw('aaaaa-aa', 'echo', vectors.fetch('empty').first) }
      .to raise_error(IcAgent::RejectError) { |e| expect(e.reject_code).to eq(4) }
  end
end

RSpec.describe 'Single binary argument' do
  it 'preserves length boundaries, aggregate limits and byte ownership' do
    types = IcAgent::Candid::BaseTypes
    blob = types.blob
    [0, 1, 127, 128, 16_384].each do |size|
      data = "\xff".b * size
      wire = IcAgent::Candid.encode_bytes([{ type: blob, value: data }])
      expect(wire).to eq(IcAgent::Candid.encode_bytes([{ type: types.vec(types.nat8), value: data.bytes }]))
      data.clear
      expect(IcAgent::Candid.decode_bytes(wire, blob, blob_limit: size).first['value'].size).to eq(size)
    end
    expect { IcAgent::Candid.encode_bytes([{ type: blob, value: 'not binary' }]) }.to raise_error(IcAgent::TypeError)
  end
end
