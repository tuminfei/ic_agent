# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.new, IcAgent::Client.new('http://127.0.0.1'))
directory = IcAgent::PublicCanisters.new(agent, network: :ic)
client = IcAgent::AI::Client.new(directory, models: { 'demo' => [:chat] })
raise unless client.capabilities('demo') == [:chat]

puts 'PASS ai capabilities'
