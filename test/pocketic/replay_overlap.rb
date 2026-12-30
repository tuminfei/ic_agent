# frozen_string_literal: true

require 'json'
require 'zlib'

# Optimistic admission at query completion, before read_state preparation.
# Preserve the measured end of each leader. No waiting or cross-wave reuse.
groups = Hash.new { |h, k| h[k] = [0, 0, 0] }
Zlib::GzipReader.open(File.join(__dir__, '../../docs/benchmarks/1.7.0-probe.jsonl.gz')) do |file|
  file.each_line do |line|
    row = JSON.parse(line)
    next unless row.fetch("kind") == "OVERLAP"
    width = row.fetch('width')
    counts = groups[[row.fetch('transport'), width]]
    row.fetch('spans').each_slice(width) do |wave|

      counts[0] += wave.size
      [1, 0].each_with_index do |index, variant|
        finish = 0
        wave.sort_by { |span| span[index] }.each do |span|
          next if span[index] < finish

          finish = span.last
          counts[variant + 1] += 1
        end
      end
    end
  end
end
abort 'Expected 8,000 reads' unless groups.size == 8 && groups.values.all? { |r| r.first == 1000 }
groups.sort.each { |(kind, width), (n, actual, early)| puts "#{kind} #{width} #{n} #{actual} #{early}" }

# Remove only the preparation interval, keeping each measured HTTP duration.
# This sensitivity test never delays a leader to collect more requests.
counts = Hash.new(0)
Zlib::GzipReader.open(File.join(__dir__, '../../docs/benchmarks/1.7.0-probe.jsonl.gz')) do |stream|
  stream.each_line do |line|
    row = JSON.parse(line)
    next unless row['kind'] == 'OVERLAP' && row['width'] == 4

    row.fetch('spans').each_slice(4) do |wave|
      finish = 0
      wave.sort_by(&:first).each do |ready, started, ended|
        next if ready < finish

        finish = ready + (ended - started)
        counts[row.fetch('transport')] += 1
      end
    end
  end
end
counts.sort.each { |kind, reads| puts "no-preparation #{kind} 4 1000 #{reads}" }

# Sensitivity only. If all read durations equalled the observed median,
# would removing preparation and transport jitter be enough at width four?
waves = Hash.new { |h, key| h[key] = [] }
Zlib::GzipReader.open(File.join(__dir__, '../../docs/benchmarks/1.7.0-probe.jsonl.gz')) do |stream|
  stream.each_line do |line|
    item = JSON.parse(line)
    next unless item['kind'] == 'OVERLAP' && item['width'] == 4

    waves[item.fetch('transport')].concat(item.fetch('spans').each_slice(4).to_a)
  end
end
waves.sort.each do |kind, batches|
  durations = batches.flatten(1).map { |_, start, finish| finish - start }.sort
  abort 'Expected 1,000 positive durations' unless durations.size == 1000 && durations.first.positive?
  median = (durations[499] + durations[500]) / 2.0
  reads = batches.sum do |wave|
    finish = -Float::INFINITY
    wave.sort_by(&:first).count do |ready, *|
      next false if ready < finish

      finish = ready + median
      true
    end
  end
  puts "median-duration #{kind} 4 1000 #{reads}"
end
