# frozen_string_literal: true

require 'rubygems/package'

package = Gem::Package.new(ARGV.fetch(0))
expected = File.readlines(File.join(__dir__, 'package_files.txt'), chomp: true)
abort 'Package manifest mismatch' unless package.contents.sort == expected.sort
requirement = package.spec.required_ruby_version
abort 'Unexpected minimum Ruby' unless requirement == Gem::Requirement.new('>= 3.4.0')
abort 'Development dependencies in gem' unless (package.spec.dependencies.map(&:name) & %w[rspec pry byebug]).empty?
puts "PASS: #{expected.size} packaged files, Ruby #{requirement}"
