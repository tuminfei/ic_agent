# frozen_string_literal: true

require 'open3'
require 'tmpdir'

Dir.mktmpdir do |dir|
  run = lambda do |*args|
    Open3.capture2e({ 'PATH' => dir }, RbConfig.ruby, File.expand_path('../bin/check-native', __dir__), *args)
  end
  bin = File.executable?('/usr/bin/true') ? '/usr/bin' : '/bin'
  tools = %w[cc make autoconf autoreconf automake libtoolize glibtoolize pkg-config]
  tools.each { |name| File.symlink(File.join(bin, "true"), File.join(dir, name)) }
  output, status = run.call
  abort 'Missing aclocal not reported' unless !status.success? && output.include?('aclocal')
  abort 'System path requires autotools' unless run.call('--system-library').last.success?
  File.symlink(File.join(bin, "true"), File.join(dir, 'aclocal'))
  abort 'Complete toolchain rejected' unless run.call.last.success?
  File.unlink(File.join(dir, 'pkg-config'))
  File.symlink(File.join(bin, "false"), File.join(dir, 'pkg-config'))
  output, status = run.call('--system-library')
  abort 'Missing library not reported' unless !status.success? && output.include?('libsecp256k1')
end
puts 'PASS native preflight positive and negative controls'
