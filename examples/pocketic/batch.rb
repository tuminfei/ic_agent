# frozen_string_literal: true

require_relative 'local'

agent, id = LocalExample.connect
args = IcAgent::Candid.encode([])
jobs = %w[get missing get].map { |name| [id, name, args] }
rows = agent.query_many(jobs, concurrency: 2, timeout: 20)
raise 'Lost input order' unless rows.map(&:index) == [0, 1, 2]
raise 'Expected one rejection' unless rows.map { |row| !!row.error } == [false, true, false]
raise 'Unexpected values' unless rows.first.value == rows.last.value

stopped = agent.query_many(jobs, concurrency: 2, cancelled: -> { true })
raise 'Cancellation failed' unless stopped.all? { |row| row.error.is_a?(IcAgent::TimeoutError) }

puts 'PASS batch order, partial failure and cancellation'
