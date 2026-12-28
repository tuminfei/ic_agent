# frozen_string_literal: true

require 'digest'
require 'rubygems/package'
require 'tmpdir'

tag, archive = ARGV
abort 'Expected a stable vX.Y.Z tag' unless /\Av(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}\z/.match?(tag)
version = tag.delete_prefix('v')
name = "ic_agent-#{version}.gem"
abort 'Unexpected release filename' unless File.basename(archive) == name
digest = Digest::SHA256.file(archive).hexdigest
abort 'Checksum mismatch' unless File.read("#{archive}.sha256").strip.split == [digest, name]
package = Gem::Package.new(archive)
spec = package.spec
expected = Gem::Specification.load('ic_agent.gemspec')
abort 'Tag, gemspec and package must agree' unless expected && spec.name == 'ic_agent' &&
  spec.version.to_s == version && spec.platform == Gem::Platform::RUBY &&
  %i[name version platform required_ruby_version dependencies extensions executables metadata].all? do |key|
    spec.public_send(key) == expected.public_send(key)
  end

abort 'Package manifest mismatch' unless package.contents.sort == expected.files.sort
Dir.mktmpdir do |dir|
  package.extract_files(dir)
  package.contents.each do |path|
    file = File.join(dir, path)
    abort "Package differs at #{path}" unless !File.symlink?(file) && File.binread(file) == File.binread(path)
  end
end
puts "Verified #{name} (#{package.contents.size} files) SHA-256 #{digest}"
