# frozen_string_literal: true

require_relative '../public_fixture'

client = IcAgent::AI::Client.new(PublicFixture.catalog)
session = IcAgent::AI::Session.new(client, model: 'llama3.1:8b', max_cycles: 100, max_turns: 2)
plan = session.prompt('Summarize this proposal', max_cycles: 30)
raise unless session.remaining == 70 && plan.method_name == 'v1_chat'

puts 'PASS ai session'
