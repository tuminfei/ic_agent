# frozen_string_literal: true

# Summarize two independent instances per backend, transport and width.
require 'json'

rows = ARGV.flat_map do |path|
  lines = File.readlines(path)
  abort 'Incomplete PocketIC run' unless lines.count { |line| line.start_with?('PASS PocketIC Management') } == 2

  lines.grep(/^\{/).map { |line| JSON.parse(line) }
end
groups = rows.group_by { |r| [r.fetch('version'), r.fetch('transport'), r.fetch('native', false), r.fetch('workers')] }
abort 'Missing benchmark groups' unless groups.size == 16
report = groups.map do |(version, transport, native, width), pair|
  complete = pair.all? do |r|
    r.fetch('count') == r.fetch('seconds').size && r.fetch('http') == r.fetch('count') * 2
  end

  abort 'Expected two complete runs' unless pair.size == 2 && complete
  times = pair.flat_map { |row| row.fetch('seconds') }.sort
  abort 'Too few samples' unless times.size >= 1000

  percentiles = [50, 95, 99].to_h do |p|
    ["p#{p}_ms", (times.fetch((p * times.size / 100.0).ceil - 1) * 1000).round(3)]
  end
  duration = pair.sum { |row| row.fetch('count') / row.fetch('qps') }
  { version: version, transport: transport, native: native, width: width,
    count: times.size, qps: (times.size / duration).round(2), **percentiles,
    runs: pair.map { |row| row.slice('cpu_s', 'gc', 'http', 'rss_kib', 'threads_after') } }
end
puts JSON.pretty_generate(report)
