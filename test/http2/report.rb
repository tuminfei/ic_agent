# frozen_string_literal: true

require 'json'
rows = ARGF.each_line.map { |line| JSON.parse(line) }
groups = rows.group_by { |r| r.values_at('width', 'protocol') }
abort 'Invalid matrix' unless groups.keys.sort == [8, 16].product(%w[h2 http1 httpx1])
passed = [8, 16].map do |width|
  stats = %w[http1 httpx1 h2].map do |kind|
    pair = groups.fetch([width, kind])
    abort unless pair.size == 2 && pair.all? do |r|
      r['delay_ms'] == 5 && r['h1_limit'] == 16 && r['seconds'].size == 32 &&
        r['connections'].positive? && r['alpn'] == (kind == 'h2' ? 'h2' : 'http/1.1') &&
        (kind != 'h2' || r['streams'] == 32 * width)
    end
    times = pair.flat_map { |r| r.fetch('seconds') }.sort
    abort unless times.all? { |s| s.finite? && s.positive? }

    [width * 64 / times.sum, times.fetch(60)]
  end
  throughput = stats.last.first / stats.first.first
  latency = stats.last.last / stats.first.last
  puts JSON.generate(width: width, stats: stats, throughput_change: throughput - 1, p95_change: latency - 1)
  throughput >= 1.15 && latency <= 1.05
end
abort 'HTTP/2 gate failed' unless passed.all?
