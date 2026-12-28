# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Actor do
  let(:did) { "service : {\n  same : (text) -> (text) query;\n}" }
  let(:agent) { instance_double(IcAgent::Agent) }

  it 'selects a DID by provenance and never falls back from invalid explicit input' do
    expect { described_class.new(agent, 'a', 'invalid') }.to raise_error(IcAgent::ValueError)
    explicit = described_class.new(agent, 'a', did)
    cached = described_class.new(agent, 'a', version: 'v1', cache: { ['a', 'v1'] => did })
    metadata = described_class.new(agent, 'a', metadata: ->(_) { did })
    expect(agent).to receive(:query_raw).once.with('a', '__get_candid_interface_tmp_hack', '4449444c0000')
                                        .and_return([{ 'value' => did }])
    actors = [explicit, cached, metadata, described_class.new(agent, 'a')]
    expect(actors.map(&:did_source)).to eq(%i[explicit cache metadata legacy])
    expect(actors.map(&:did_sha256).uniq.length).to eq(1)
    expect(agent).to receive(:query_raw).exactly(4).times.with(
      'a', 'same', '4449444c0001710178', [kind_of(IcAgent::Candid::TextClass)], 'a'
    ).and_return([{ 'value' => 'x' }])
    actors.each { |actor| expect(actor.same('x')).to eq(['x']) }
  end

  it 'does not shadow Ruby methods' do
    actor = described_class.new(agent, 'a', did.sub('same', 'class'))
    expect(actor.class).to eq(described_class)
    expect(agent).to receive(:query_raw).and_return([{ 'value' => 'ok' }])
    expect(actor.invoke('class', 'x')).to eq(['ok'])
  end

  it 'isolates query and update signatures during alternating and parallel dispatch' do
    adapter = Class.new do
      def query_raw(id, _, args, returns, route)
        raise 'query route' unless route == 'a' && id == route
        raise 'query arguments' unless IcAgent::Candid.decode(args).first['value'] == 'x'

        IcAgent::Candid.decode('4449444c0001710178', returns)
      end

      def update_raw(id, _, args, returns, route)
        raise 'update route' unless route == 'b' && id == route
        raise 'update arguments' unless IcAgent::Candid.decode(args).first['value'] == 128

        IcAgent::Candid.decode('4449444c00017d8001', returns)
      end
    end.new
    a = described_class.new(adapter, 'a', did)
    b = described_class.new(adapter, 'b', did.gsub('text', 'nat').sub(' query', ''))
    checks = [
      -> { raise 'query mismatch' unless a.same('x') == ['x'] },
      -> { raise 'update mismatch' unless b.same(128) == [128] }
    ]
    100.times { checks.each(&:call) }
    checks.map { |check| Thread.new { 100.times { check.call } } }.each(&:value)
    expect(IcAgent::Canister.instance_methods).not_to include(:same)
  end
end

RSpec.describe 'Explicit DID validation' do
  it 'rejects unnamed methods and unknown argument types before fetching anything' do
    agent = instance_double(IcAgent::Agent)
    expect(agent).not_to receive(:query_raw)
    [': (text)', 'read : (Undefined)'].each do |signature|
      expect { IcAgent::Actor.new(agent, 'a', "service : {\n  #{signature} -> (nat) query;\n}") }
        .to raise_error(IcAgent::ValueError)
    end
  end
end
