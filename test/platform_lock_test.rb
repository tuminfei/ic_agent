# frozen_string_literal: true

require_relative 'platform_lock'

lock = File.binread(File.expand_path('../Gemfile.lock', __dir__))
%w[x86_64-linux aarch64-linux].each do |platform|
  copy = BaselineLock.linux(lock, platform)
  abort 'Platform missing' unless copy.include?("PLATFORMS\n  #{platform}\n")
  abort 'Dependency drift' unless copy.sub(platform, 'arm64-darwin-22') == lock
end
begin
  BaselineLock.linux(lock.sub('rspec (3.12.0)', 'rspec (3.12.1)'), 'x86_64-linux')
  abort 'Accepted version drift'
rescue RuntimeError => e
  raise unless e.message == 'Unreviewed baseline lock'
end
puts 'PASS: two Linux platforms, no dependency changes, modified lock rejected'
