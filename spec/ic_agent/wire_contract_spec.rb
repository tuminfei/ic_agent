# frozen_string_literal: true

RSpec.describe IcAgent::Candid do
  let(:t) { described_class::BaseTypes }

  it 'checks vector element types even for empty nested containers' do
    wire = t.vec(t.record('value' => t.vec(t.nat)))
    view = t.vec(t.record('value' => t.vec(t.text)))
    [[], [{ 'value' => [] }]].each do |value|
      data = described_class.encode([{ type: wire, value: value }])
      expect { described_class.decode(data, view) }.to raise_error(IcAgent::ValueError)
    end
  end

  it 'checks function modes and service method signatures in empty and populated vectors' do
    query = t.func([t.nat], [], ['query'])
    other = t.func([t.text], [], ['query'])
    update = t.func([t.nat], [], [])
    [[query, update], [query, other], [t.service('run' => query), t.service('run' => other)]].each do |wire, view|
      reference = wire.is_a?(described_class::FuncClass) ? [[4], 'run'] : [4]
      [[], [reference]].each do |values|
        data = described_class.encode([{ type: t.vec(wire), value: values }])
        expect { described_class.decode(data, t.vec(view)) }.to raise_error(IcAgent::ValueError)
        expect(described_class.decode(data, t.vec(wire)).first.fetch('value').size).to eq(values.size)
      end
    end
    expect { IcAgent::Actor.new(nil, 'a', "service : {\n  same : (text) -> (nat) oneway;\n}") }
      .to raise_error(IcAgent::ValueError)
  end

  it 'refuses lossy byte arrays for every form of principal' do
    [[260], [-1], [0.2], [0] * 30].each do |bytes|
      [t.principal, t.service({}), t.func([], [], [])].each do |type|
        value = type.is_a?(described_class::FuncClass) ? [bytes, 'run'] : bytes
        expect { described_class.encode([{ type: type, value: value }]) }.to raise_error(IcAgent::ValueError)
      end
    end
  end

  it 'rejects ambiguous function modes before generating wire data' do
    expect { t.func([], [t.nat], ['oneway']) }.to raise_error(IcAgent::ValueError)
    expect { t.func([], [], %w[query composite_query]) }.to raise_error(IcAgent::ValueError)
  end
end
