# frozen_string_literal: true

require 'json'
require 'zlib'

# Run after typed_summary.rb validates every row. Never pool different rounds.
groups = Hash.new { |h, k| h[k] = { 'hex' => [], 'binary' => [] } }
Zlib::GzipReader.open(ARGV.fetch(0)) do |stream|
  stream.each_line do |line|
    row = JSON.parse(line)
    single = row.key?('seconds')
    pair = groups[[row.fetch('round'), row.fetch('transport'), single ? 'single' : 'paired']]
    if single
      pair.fetch(row.fetch('hex') ? 'hex' : 'binary').concat(row.fetch('seconds'))
    else
      pair.each { |key, values| values.concat(row.fetch(key)) }
    end
  end
end
expected = [1, 2, 3].product(%w[default pool], %w[single paired])
abort 'Bad groups' unless groups.keys.sort == expected.sort
passed = expected.count do |key|
  old, current = groups.fetch(key).values.map do |times|
    abort 'Bad samples' unless times.size == (key.last == 'single' ? 1000 : 2000) && times.all? { |t| t.positive? && t.finite? }

    times.sort.fetch((times.size * 95 / 100) - 1)
  end
  puts format('%s p95 regression %+.2f%%', key.join(' '), 100 * (current / old - 1))
  current <= old * 1.05
end
puts "#{passed}/12 groups passed"
if ARGV[1]
  row = File.readlines(ARGV[1]).map { |line| JSON.parse(line) }.fetch(3)
  abort 'Expected 1 MiB preparation data' unless row.fetch('size') == 1 << 20
  legacy, binary = %w[hex binary].map do |key|
    samples = row.fetch(key).sort
    abort 'Invalid preparation times' unless samples.size == 100 && samples.all? { |n| n.positive? && n.finite? }

    (samples[49] + samples[50]) / 2.0
  end
  puts format('1 MiB preparation reduction %.2f%%', 100 * (1 - binary / legacy))
  abort 'Preparation reduction below 50%' unless binary <= legacy * 0.5
end
abort 'p95 regression over 5%' unless passed == expected.size
