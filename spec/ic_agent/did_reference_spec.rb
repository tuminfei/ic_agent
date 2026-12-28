# frozen_string_literal: true

require 'spec_helper'
require 'json'
require_relative '../../test/did/upstream/signature_check'

RSpec.describe DidSignatureCheck do
  # Handwritten, deliberately out of name order as in the imported official example.
  let(:graph) do
    { 'methods' => [['z', 0], ['a', 1]],
      'nodes' => [['func', ['query'], [2, 3], [4]], ['func', [], [], []],
                  ['nat'], ['text'], ['record', [[7, 5]]], ['opt', 4]] }
  end
  let(:table) do
    IcAgent::Ast::Compiler.compile('type T = record { 7:opt T }; service:{ a:()->(); z:(nat,text)->(T) query }')
  end

  it 'matches a recursive signature by method name regardless of import order' do
    expect(described_class.new(graph).check(table)).to eq(2)
  end

  it 'rejects positional, mode, field ID, recursive target and method set changes' do
    [
      ->(g) { g['nodes'][0][2].reverse! },
      ->(g) { g['nodes'][0][1].clear },
      ->(g) { g['nodes'][4][1][0][0] = 8 },
      ->(g) { g['nodes'][5][1] = 2 },
      ->(g) { g['methods'].pop }
    ].each do |change|
      altered = JSON.parse(JSON.generate(graph))
      change.call(altered)
      expect { described_class.new(altered).check(table) }.to raise_error(RuntimeError, /expected/)
    end
  end
end
