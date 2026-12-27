# frozen_string_literal: true

require 'json'
require 'open3'
require 'tempfile'
require 'rbconfig'

def report(rows)
  Tempfile.create('observations') do |file|
    file.write(JSON.generate(rows))
    file.flush
    Open3.capture3(RbConfig.ruby, File.expand_path('../bin/upstream-report', __dir__), file.path)
  end
end

change = { source: 'interface', revision: 'fixture.1' }
out, err, status = report([change, change, { source: 'ruby', revision: '4.1.0' }])
abort err unless status.success?
abort out unless out.lines.size == 1 && ['https://docs.internetcomputer.org', 'P0',
  'Protocol / Certification', 'C1-C4', 'fixture.1'].all? { |part| out.include?(part) }
bad, _, status = report([change, { source: 'unknown', revision: '1' }])
abort 'Unknown source emitted a partial report' if status.success? || !bad.empty?
puts 'PASS: one recommendation, duplicate and unchanged suppressed, unknown source rejected'
