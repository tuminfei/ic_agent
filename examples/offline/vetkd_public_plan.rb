# frozen_string_literal: true

require_relative '../public_fixture'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
management = IcAgent::Standards::Management.new(agent)
plan = management.vetkd_key_request(name: 'test_key_1', context: 'example'.b, max_cycles: 100)
raise unless plan.method_name == 'vetkd_public_key'

puts 'PASS vetkd public plan'
