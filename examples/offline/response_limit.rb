# frozen_string_literal: true

require_relative '../public_fixture'

config = IcAgent::AgentConfig.new(max_response_bytes: 1 << 20)
config.open(IcAgent::Identity.anonymous) { |agent| raise unless agent.verify_query_signatures? }
raise unless config.max_response_bytes == 1_048_576

puts 'PASS response limit'
