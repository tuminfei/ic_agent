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

# ICP-065: dispatch ready queries closer together through a dedicated batch
# dispatcher. Model smaller ready-time gaps without extending leader lifetime.
# This is sensitivity analysis, not a measured speedup or permission to wait.
waves.sort.each do |kind, batches|
  [90, 75, 50, 25].each do |percent|
    count = batches.sum do |wave|
      first = wave.map(&:first).min
      finish = -Float::INFINITY
      wave.sort_by(&:first).count do |ready, started, ended|
        arrival = (ready - first) * percent.fdiv(100)
        next false if arrival < finish

        finish = arrival + (ended - started)
        true
      end
    end
    puts "ready-gap-#{percent}% #{kind} 4 1000 #{count}"
  end
end

# Dispatch a speculative read at the first ready point in each wave and
# overlap 50% of the *remaining* query latency with that read. Never reuse
# completed reads. Compare full service durations with shorter pooled reads.
waves.sort.each do |kind, batches|
  [100, 75].each do |service|
    reads = batches.sum do |wave|
      first = wave.map(&:first).min
      finish = -Float::INFINITY
      wave.sort_by(&:first).count do |ready, started, ended|
        arrival = (ready - first) * 0.5
        next false if arrival < finish

        finish = arrival + (ended - started) * service.fdiv(100)
        true
      end
    end
    puts "overlap-half-service-#{service}% #{kind} 4 1000 #{reads}"
  end
end

# A fixed scheduling cost differs from proportional speedup. Model removing
# up to one half of a typical read from follower readiness (e.g. a worker
# handoff), without moving the leader or extending its actual HTTP duration.
waves.sort.each do |kind, batches|
  times = batches.flatten(1).map { |_, start, finish| finish - start }.sort
  saving = (times.fetch(499) + times.fetch(500)) / 4.0
  reads = batches.sum do |wave|
    first = wave.map(&:first).min
    finish = -Float::INFINITY
    wave.sort_by(&:first).count do |ready, started, ended|
      raise 'Invalid span' unless ready <= started && started <= ended

      arrival = [first, ready - saving].max
      next false if arrival < finish

      finish = arrival + (ended - started)
      true
    end
  end
  puts "fixed-handoff #{kind} 4 1000 #{reads} saving_seconds=#{saving}"
end

# Diagnostic lower bound for each measured wave. Even if every reader
# could join any naturally overlapping interval, disjoint intervals must
# still use distinct reads. Never change the SDK based on this model alone.
waves.sort.each do |kind, batches|
  disjoint = batches.sum do |wave|
    finish = -Float::INFINITY
    wave.sort_by(&:last).count do |ready, started, ended|
      raise 'Invalid interval' unless ready <= started && started < ended
      next false if ready < finish

      finish = ended
      true
    end
  end
  puts "disjoint-bound #{kind} 4 1000 #{disjoint}"
end
