# frozen_string_literal: true

require 'json'
require 'zlib'

# Input is one three-round run from a single environment. Do not pool platforms.
groups = Hash.new { |h, k| h[k] = [] }
Zlib::GzipReader.open(ARGV.fetch(0)) do |stream|
  stream.each_line do |line|
    row = JSON.parse(line)
    key = [row.fetch('round'), row.fetch('transport')]
    if row.key?('seconds')
      abort 'Invalid path' unless [true, false].include?(row.fetch('hex'))
      groups[key + ['single', row.fetch('hex') ? 'hex' : 'binary']] << row
    else
      %w[hex binary].each { |mode| groups[key + ['paired', mode]] << row.merge('seconds' => row.fetch(mode)) }
    end
  end
end
expected = [1, 2, 3].product(%w[default pool], %w[single paired], %w[hex binary])
abort 'Missing groups' unless groups.keys.sort == expected.sort

puts 'round transport group path samples p50_ms p95_ms p99_ms qps cpu_s allocations gc peak_rss_bytes'
expected.each do |key|
  rows = groups.fetch(key)
  samples = key[2] == 'single' ? 250 : 500
  abort 'Invalid sample count' unless rows.size == 4 && rows.all? { |r| r.fetch('seconds').size == samples }

  times = rows.flat_map { |r| r.fetch('seconds') }.sort
  abort 'Invalid duration' unless times.all? { |v| v.positive? && v.finite? }

  percentiles = [0.50, 0.95, 0.99].map { |q| (times.fetch((q * times.size).ceil - 1) * 1000).round(4) }
  resources = %w[cpu allocations gc].map do |field|
    key[2] == 'single' ? rows.sum { |r| r.fetch(field) }.round(4) : '-'
  end
  peak = rows.filter_map { |r| r['peak_rss_bytes'] }.max
  puts [*key, times.size, *percentiles, (times.size / times.sum).round(1), *resources, peak || '-'].join(' ')
end
