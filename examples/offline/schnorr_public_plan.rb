# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
management = IcAgent::Standards::Management.new(agent)
plan = management.schnorr_key_request(name: 'test_key_1', path: ['app'.b], algorithm: :ed25519, max_cycles: 100)
raise unless plan.method_name == 'schnorr_public_key'

puts 'PASS schnorr public plan'
