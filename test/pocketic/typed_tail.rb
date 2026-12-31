# frozen_string_literal: true

require 'json'

# Diagnostic runs only. Durations are nested, never add them together.
ARGF.each_line.with_index do |line, run|
  next unless line.start_with?('{')

  row = JSON.parse(line)
  times = row.fetch('seconds')
  samples = row.fetch('timeline')
  abort 'Incomplete timeline' unless times.size == 250 && samples&.size == times.size
  ranks = times.each_index.sort_by { |i| times[i] }
  p95, p99 = [95, 99].map { |q| times[ranks[(q * times.size).fdiv(100).ceil - 1]] }
  tail = ranks.select { |i| times[i] >= p99 }.map do |i|
    # Nested spans overlap. Rank individual durations without summing them.
    spans = samples[i].fetch('events')
    raise 'Invalid event' unless spans.all? { |_, duration, at| duration.between?(0, at) && at <= times[i] }
    samples[i].merge(index: i, seconds: times[i], longest_span: spans.max_by { |event| event[1] }&.first)
  end
  phases = samples.flat_map { |s| s.fetch('events') }.group_by(&:first).transform_values do |events|
    durations = events.map { |event| event[1] }.sort
    { count: events.length, p99: durations[(durations.size * 0.99).ceil - 1] }
  end
  puts JSON.generate(phases: phases, run: run, transport: row.fetch('transport'), count: times.size,
                     p95: p95, p99: p99, tail: tail)
end
