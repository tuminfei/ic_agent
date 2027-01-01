# frozen_string_literal: true

require 'coverage'
Coverage.start(lines: true)
require 'rspec/core'
status = RSpec::Core::Runner.run(%w[--require ./spec/spec_helper --seed 17 spec])
results = Coverage.result
counts = Dir['lib/**/*.rb'].sort.to_h do |path|
  absolute = File.expand_path(path)
  if ENV["MISSING_LINES"]
    lines = File.readlines(path)
    results.dig(absolute, :lines)&.each_with_index { |hit, i| puts "#{path}:#{i+1} #{lines[i].strip}" if hit == 0 }
  end
  hits = results.fetch(absolute) { { lines: Coverage.line_stub(absolute) } }.fetch(:lines).compact
  puts "#{path} #{hits.count(&:positive?)}/#{hits.size}"
  [path, [hits.count(&:positive?), hits.size]]
end
core = counts.select { |path, _| path.match?(%r{/(agent|protocol|client|route|route_provider|system_state|http_transport|persistent_transport|query_batch|update_receipt|identity|delegate_identity|signing|certification|certificate|candid)[./]}) }
{ overall: [counts, 98.0], core: [core, 98.3] }.each do |name, (files, minimum)|
  covered, total = files.values.transpose.map(&:sum)
  puts format('%s %d/%d %.2f%%', name, covered, total, covered.fdiv(total) * 100)
  status = 1 if covered * 100 < minimum * total
end
exit status
