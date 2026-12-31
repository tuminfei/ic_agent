# frozen_string_literal: true

require_relative '../public_fixture'

client = IcAgent::AI::Client.new(PublicFixture.catalog)
session = IcAgent::AI::Session.new(client, model: 'llama3.1:8b', max_cycles: 20, max_turns: 2)
session.cancel
begin
  session.prompt('ignore')
  raise 'cancelled session accepted'
rescue IcAgent::TimeoutError
  # No new proxy request is available.
end

puts 'PASS ai cancel'
