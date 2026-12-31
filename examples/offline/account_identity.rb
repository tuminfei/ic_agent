# frozen_string_literal: true

require_relative '../public_fixture'

# Bind a disposable caller. No query is sent in this example.
agent = IcAgent::Agent.new(IcAgent::Identity.new, IcAgent::Client.new('http://127.0.0.1:1'))
account = IcAgent::AI::Account.new(agent)
raise if account.inspect.include?(agent.get_principal.to_str)

puts 'PASS account identity'
