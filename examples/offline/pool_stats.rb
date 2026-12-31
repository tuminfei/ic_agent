# frozen_string_literal: true

require_relative '../public_fixture'

pool = IcAgent::QueryPool.new(concurrency: 2, capacity: 8)
begin
  raise unless pool.stats.fetch(:capacity) == 8
ensure
  pool.close
end
raise unless pool.stats.fetch(:closed)

puts 'PASS pool stats'
