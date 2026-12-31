# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
management = IcAgent::Standards::Management.new(agent)
plan = management.ecdsa_key_request(name: 'example', curve: :secp256r1, path: ['invoice'.b], max_cycles: 10)
raise unless plan.method_name == 'ecdsa_public_key'

puts 'PASS key plan'
