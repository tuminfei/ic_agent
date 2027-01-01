# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.new, IcAgent::Client.new('http://127.0.0.1'))
directory = IcAgent::PublicCanisters.new(agent, network: :ic)
client = IcAgent::AI::Client.new(directory, models: { 'demo' => [:chat] })
session = IcAgent::AI::Session.new(client, model: 'demo', max_turns: 2, max_cycles: 50)
key = SecureRandom.random_bytes(32)
snapshot = session.export_state(agent: agent, revision: 'job-1', key: key)
restored = IcAgent::AI::Session.restore(client, agent: agent, revision: 'job-1', key: key, snapshot: snapshot, model: 'demo', max_cycles: 50)
raise unless restored.prompt('Read the proposal').max_cycles == 50

puts 'PASS ai resume'
