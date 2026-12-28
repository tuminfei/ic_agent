# frozen_string_literal: true

require 'bundler/gem_tasks'

namespace :test do
  desc 'Run offline SDK unit tests'
  task :unit do
    sh 'bundle exec rspec --seed 17 spec/ic_agent spec/version_spec.rb'
  end

  desc 'Replay the 0.2.1 public contracts'
  task :compatibility do
    sh 'bundle exec rspec --seed 17 spec/compatibility'
  end

  desc 'Check legacy byte vectors and installation fixtures'
  task :conformance do
    ruby 'test/legacy_fixture_test.rb'
    ruby 'test/cbor_test.rb'
    ruby 'test/governance_test.rb'
    ruby 'test/archive_test.rb'
    ruby 'test/native_test.rb'
    ruby 'test/install_check.rb'
  end
end

desc 'Audit focused contracts and both offline seeds'
task :verify do
  ruby 'bin/verify-offline'
  ruby 'test/native_test.rb'
  ruby 'test/install_check.rb'
end

task default: :verify

namespace :test do
  desc 'Run two isolated PocketIC counters on loopback'
  task :integration do
    require 'digest'
    Dir.chdir('test/pocketic') do
      File.foreach('SHA256SUMS') do |line|
        digest, path = line.split
        abort "Invalid fixture #{path}" unless Digest::SHA256.file(path).hexdigest == digest
      end
      sh 'node', 'run.cjs'
    end
  end
end

namespace :test do
  desc 'Measure offline release coverage including unloaded Ruby files'
  task :coverage do
    ruby 'test/coverage.rb'
  end

  desc 'Check installed Steep consumer contracts and the negative fixture'
  task :types do
    ruby "test/types/inventory.rb"
    Bundler.with_unbundled_env { sh 'bash test/types/check.sh' }
  end
end
