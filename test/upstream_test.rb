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
py_pin = { source: 'icp-py-core', revision: '2.3.1' }
out, _, status = report([py_pin])
abort out unless status.success? && out.include?('BLOCKED')
py_pin[:sha256] = 'b9148fb5f23923eeacfee638426d6baf207b32225b0dbfac2b01893f1ca87dfd'
out, _, status = report([py_pin.merge(sha256: '0' * 64)])
abort out unless status.success? && out.include?('SHA-256 changed')
out, _, status = report([change, py_pin.merge(sha256: 'invalid')])
abort 'Invalid checksum emitted a partial report' if status.success? || !out.empty?
py_change = py_pin.merge(revision: '2.3.2')
out, err, status = report([py_pin, py_change, py_change])
abort err unless status.success?
abort out unless out.lines.size == 1 && out.include?('[icp-py-core](https://pypi.org/project/icp-py-core/)') &&
                 out.include?("#{py_pin[:revision]} -> #{py_change[:revision]}")
bad, _, status = report([change, { source: 'unknown', revision: '1' }])
abort 'Unknown source emitted a partial report' if status.success? || !bad.empty?
puts 'PASS: one recommendation, duplicate and unchanged suppressed, unknown source rejected'
