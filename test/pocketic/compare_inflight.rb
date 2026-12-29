# frozen_string_literal: true

require 'json'

rows = ARGV.flat_map do |path|
  lines = File.readlines(path)
  abort 'Incomplete run' unless lines.grep(/^PASS PocketIC Management/).size == 2

  samples = lines.grep(/^\{/).map { |line| JSON.parse(line) }
  widths = samples.map { |row| row.fetch('workers') }
  abort 'Missing concurrency profile' unless widths == [1, 4, 8, 16] * 2

  samples
end
groups = rows.group_by { |row| row.values_at('version', 'transport', 'native', 'experiment', 'workers') }
abort 'No benchmark logs supplied' if groups.empty?

report = groups.map do |(version, transport, native, experiment, width), runs|
  times = runs.flat_map { |r| r.fetch('seconds') }.sort
  valid = runs.all? { |r| r.fetch('count') == r.fetch('seconds').size }
  abort 'Incomplete group' unless valid && [2, 4].include?(runs.size) && (!native || times.size >= 1000)

  stats = [50, 95, 99].to_h { |p| ["p#{p}_ms", (times.fetch((p * times.size / 100.0).ceil - 1) * 1000).round(3)] }
  duration = runs.sum { |r| r.fetch('count') / r.fetch('qps') }
  { version: version, transport: transport, native: native, experiment: experiment, width: width,
    count: times.size, http_per_query: runs.sum { |r| r.fetch('http') }.fdiv(times.size),
    qps: (times.size / duration).round(2), **stats,
    runs: runs.map { |r| r.slice('cpu_s', 'gc', 'allocations', 'http', 'rss_kib', 'threads_after') } }
end
puts JSON.pretty_generate(report)
