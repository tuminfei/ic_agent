# frozen_string_literal: true

require_relative '../public_fixture'

client = IcAgent::AI::Client.new(PublicFixture.catalog, models: { 'chat' => [:chat] }, tools: { 'weather' => ['city'] })
begin
  client.chat(messages: [{ 'user' => { 'content' => 'Weather?' } }], model: 'chat', max_cycles: 10)
  raise 'Unsupported model accepted'
rescue ArgumentError
  # Choose a model with explicit tool support before planning.
end

puts 'PASS ai tool policy'
