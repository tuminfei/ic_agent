# frozen_string_literal: true

require_relative '../public_fixture'

require 'tmpdir'
Dir.mktmpdir do |dir|
  File.write(File.join(dir, 'index.html'), 'demo')
  plan = IcAgent::CertifiedAssets.diff(dir, manifest: { '/old' => '0' * 64 }, chunk_size: 2)
  raise unless plan.chunks.fetch('/index.html').fetch(:count) == 2
end

puts 'PASS asset chunks'
