# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe 'LLM application interoperability' do
  let(:path) { File.expand_path('../../test/fixtures/ai', __dir__) }

  it 'decodes independent JS messages and preserves all optional and nested fields' do
    did = File.read(File.join(path, 'llm.did'))
    expect(Digest::SHA256.hexdigest(did)).to eq('0c751507e79d9b54c8ccf8fffc2da6d473af7ae6e78dd548d74951daaa0acd70')
    args, results = IcAgent::Ast::Compiler.compile(did).fetch('v1_chat')
    vectors = JSON.parse(File.read(File.join(path, 'vectors.json')))
    expect(vectors.size).to eq(5)
    vectors.each do |row|
      types = row.fetch('side') == 'request' ? args : results
      value = row.fetch('value')
      wire = [row.fetch('hex')].pack('H*')
      expect(IcAgent::Candid.decode_bytes(wire, types).first.fetch('value')).to eq(value)
      fields = [{ type: types.first, value: value }]
      bytes = IcAgent::Candid.encode_bytes(fields)
      expect(IcAgent::Candid.encode(fields)).to eq(bytes.unpack1('H*'))
      expect(IcAgent::Candid.decode_bytes(bytes, types).first.fetch('value')).to eq(value)
    end
  end
end
