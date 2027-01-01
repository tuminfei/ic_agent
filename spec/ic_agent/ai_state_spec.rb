# frozen_string_literal: true

RSpec.describe IcAgent::AI::Session do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.new, nil) }
  let(:directory) { IcAgent::PublicCanisters.new(agent, network: :ic) }
  let(:client) { IcAgent::AI::Client.new(directory, models: { 'demo' => [:chat] }) }
  let(:session) { described_class.new(client, model: 'demo', max_cycles: 50, max_turns: 3) }
  let(:binding_args) { { agent: agent, key: 'k' * 32, revision: 'example-1' } }
  let(:snapshot) { session.export_state(**binding_args) }
  let(:settings) { binding_args.merge(snapshot: snapshot, model: 'demo', max_cycles: 50) }

  it 'checks the current client identity and verification policy independently' do
    peer = IcAgent::Agent.new(agent.identity, nil, verify_query_signatures: false)
    other = IcAgent::AI::Client.new(IcAgent::PublicCanisters.new(peer, network: :ic))
    insecure = described_class.new(other, model: 'demo', max_cycles: 50, max_turns: 3)
    expect { insecure.export_state(**binding_args) }.to raise_error(IcAgent::VerificationError)
    expect { described_class.restore(other, **settings) }.to raise_error(IcAgent::VerificationError)
  end

  it 'checks identity again at export even with a separate verified agent' do
    peer = IcAgent::Agent.new(agent.identity, nil)
    session
    agent.identity = IcAgent::Identity.new
    expect { session.export_state(**binding_args.merge(agent: peer)) }.to raise_error(IcAgent::VerificationError)
  end

  it 'restores only completed turns and preserves spent cycles' do
    plan = session.prompt('hello')
    expect { session.export_state(**binding_args) }.to raise_error(IcAgent::ProtocolError)
    allow(directory).to receive(:decode_proxy).and_return('message' => { 'tool_calls' => [], 'content' => ['ok'] })
    session.accept(plan, ''.b, spent_cycles: 10)
    restored = described_class.restore(client, **settings)
    expect(restored.remaining).to eq(40)
    expect(restored.turns).to eq(1)
    expect { session.prompt('reuse') }.to raise_error(IcAgent::TimeoutError)
    expect(restored.prompt('next').max_cycles).to eq(40)
  end

  it 'refuses a different authenticated principal' do
    other = IcAgent::Agent.new(IcAgent::Identity.new, nil)
    expect { described_class.restore(client, **settings.merge(agent: other)) }.to raise_error(IcAgent::VerificationError)
  end

  it 'rejects expired state' do
    snapshot
    allow(Time).to receive(:now).and_return(Time.now + 60)
    expect { described_class.restore(client, **settings) }.to raise_error(IcAgent::TimeoutError)
  end

  [{ revision: 'other' }, { key: 'x' * 32 }, { snapshot: '' }, { model: 'other' }, { max_cycles: 49 }].each_with_index do |diff, i|
    it "rejects changed state or budgets #{i}" do
      expect { described_class.restore(client, **settings.merge(diff)) }.to raise_error(IcAgent::VerificationError)
    end
  end

  [false, {}, { 'demo' => [] }, { 'demo' => [:other] }, { 'demo' => [:chat, :execute] }].each do |models|
    it "refuses invalid models #{models}" do
      expect { IcAgent::AI::Client.new(directory, models: models) }.to raise_error(ArgumentError)
    end
  end

  it 'rejects unknown models and unsupported tools' do
    expect { client.capabilities('other') }.to raise_error(ArgumentError)
    restricted = IcAgent::AI::Client.new(directory, models: { 'demo' => [:chat] }, tools: { 'read' => [] })
    expect { restricted.chat(messages: [{}], model: 'demo', max_cycles: 1) }.to raise_error(ArgumentError)
  end

  def parse(text)
    IcAgent::AI.structured_output({ 'content' => [text], 'tool_calls' => [] }, schema: { 'items' => [{ 'n' => :integer }] })
  end

  it 'validates bounded nested output' do
    expect(parse('{"items":[{"n":2}]}').dig('items', 0, 'n')).to eq(2)
  end

  ['{"items":[{"n":true}]}', '{"items":[{"n":1,"n":2}]}', '{"items":null}',
   JSON.generate('items' => Array.new(129) { { 'n' => 2 } })].each_with_index do |text, i|
    it "rejects invalid nested results #{i}" do
      expect { parse(text) }.to raise_error(IcAgent::ProtocolError)
    end
  end
end

RSpec.describe 'AI agent binding and tool budgets' do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.new, nil) }
  let(:directory) { IcAgent::PublicCanisters.new(agent, network: :ic) }
  let(:client) { IcAgent::AI::Client.new(directory, tools: { 'lookup' => ['city'] }) }

  it 'refuses to move a snapshot to another client identity' do
    session = IcAgent::AI::Session.new(client, model: 'm', max_turns: 2, max_cycles: 20)
    params = { agent: agent, key: 'x' * 32, revision: 'id' }
    token = session.export_state(**params)
    other = IcAgent::AI::Client.new(IcAgent::PublicCanisters.new(IcAgent::Agent.new(IcAgent::Identity.new, nil), network: :ic))
    expect { IcAgent::AI::Session.restore(other, snapshot: token, model: 'm', max_cycles: 20, **params) }
      .to raise_error(IcAgent::VerificationError)
  end

  [[17, 1], [1, 65_537], [2, 32_769]].each do |count, bytes|
    it "bounds #{count} tool calls of #{bytes} bytes" do
      plan = client.chat(messages: [{ 'user' => { 'content' => 'read' } }], model: 'm', max_cycles: 1)
      fn = { 'name' => 'lookup', 'arguments' => [{ 'name' => 'city', 'value' => 'a' * bytes }] }
      calls = Array.new(count) { |i| { 'id' => i.to_s, 'function' => fn } }
      allow(directory).to receive(:decode_proxy).and_return('message' => { 'tool_calls' => calls })
      expect { client.decode(plan, ''.b, spent_cycles: 1, deadline: Float::INFINITY) }.to raise_error(IcAgent::ProtocolError)
    end
  end
end
