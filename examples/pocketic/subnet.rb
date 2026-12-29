# frozen_string_literal: true

require_relative 'local'

agent, id = LocalExample.connect
info = IcAgent::SystemState.subnet_for_canister(agent, id)
raise 'Unexpected subnet' unless info.id == ENV.fetch('EXAMPLE_SUBNET')
raise 'Missing certified ranges' if info.ranges.empty?

puts 'PASS certified subnet and ranges'
