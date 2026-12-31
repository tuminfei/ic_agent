# frozen_string_literal: true

require_relative '../public_fixture'

message = { 'tool_calls' => Array.new(0, 0), 'content' => ['{"total":2}'] }
output = IcAgent::AI.structured_output(message, schema: { 'total' => :integer })
raise unless output.fetch('total') == 2

puts 'PASS model output'
