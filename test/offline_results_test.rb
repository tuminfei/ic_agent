# frozen_string_literal: true

require_relative 'offline_results'

def must_reject(message)
  yield
rescue RuntimeError => e
  raise unless e.message.include?(message)
else
  abort "Expected rejection: #{message}"
end

paths = OfflineResults::BASELINE.keys
rows = OfflineResults::BASELINE.flat_map do |file, count|
  Array.new(count) { |i| ["./#{file}[1:#{i + 1}]", 'passed'] }
end
report = { 'offline' => true, 'seed' => 17, 'examples' => rows }
validate = ->(changes) { OfflineResults.validate!(report.merge(changes), paths, 17) }
ids = validate.call({})
OfflineResults.compare!(ids.first(1), ids, validate.call('examples' => rows.reverse))
must_reject('Empty') { validate.call('examples' => []) }
must_reject('Missing') { validate.call('examples' => rows.drop(1)) }
must_reject('Duplicate') { validate.call('examples' => rows + [rows.first]) }
must_reject('Non-passing') { validate.call('examples' => [[rows.first.first, 'pending']] + rows.drop(1)) }
must_reject('Non-passing') { validate.call('examples' => [[rows.first.first, 'failed']] + rows.drop(1)) }
must_reject('Network') { validate.call('offline' => false) }
must_reject('Seed') { validate.call('seed' => 91) }
must_reject('Different') { OfflineResults.compare!([], ids, ids.drop(1)) }
must_reject('Focused') { OfflineResults.compare!(['missing'], ids, ids) }
puts 'PASS: synthetic report validation and nine rejection cases'
