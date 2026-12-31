# frozen_string_literal: true

require_relative '../public_fixture'

before = { 'log_memory_limit' => 4096 }
changes = IcAgent::Standards::Management.settings_diff(before, 'log_memory_limit' => 8192)
raise unless changes.fetch('log_memory_limit') == [4096, 8192]

puts 'PASS settings preview'
