# frozen_string_literal: true

require_relative '../public_fixture'

bytes = IcAgent::Standards::Management.log_memory_limit(64 * 1024)
raise unless bytes == 65_536

puts 'PASS log budget'
