# frozen_string_literal: true

require_relative '../public_fixture'

client = IcAgent::AI::Client.new(PublicFixture.catalog)
session = IcAgent::AI::Session.new(client, model: 'example', max_cycles: 5, max_turns: 1, context_bytes: 4)
begin
  session.prompt('too long')
  raise 'expected budget failure'
rescue IcAgent::ProtocolError
  raise unless session.remaining == 5
end

puts 'PASS context limit'
