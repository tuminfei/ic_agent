# frozen_string_literal: true

require_relative '../public_fixture'

ai = IcAgent::AI::Client.new(PublicFixture.catalog, tools: { 'weather' => ['city'] })
messages = [{ 'user' => { 'content' => 'Weather in Tokyo?' } }]
plan = ai.chat(messages: messages, model: 'llama3.1:8b', max_cycles: 100)
raise unless plan.method_name == 'v1_chat' && !plan.inspect.include?('Tokyo')

puts 'PASS chat plan'
