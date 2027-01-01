# frozen_string_literal: true

require_relative '../public_fixture'

message = { 'content' => ['{"items":[{"name":"one"}]}'], 'tool_calls' => Array.new }
data = IcAgent::AI.structured_output(message, schema: { 'items' => [{ 'name' => :string }] })
raise unless data.dig('items', 0, 'name') == 'one'

puts 'PASS nested output'
