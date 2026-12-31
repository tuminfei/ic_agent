# frozen_string_literal: true

require_relative '../public_fixture'

require 'tmpdir'

Dir.mktmpdir do |dir|
  did = File.join(dir, 'sample.did')
  File.write(did, 'service : { read : () -> (nat) query; save : (nat) -> () }')
  IcAgent::Codegen.generate(did, name: 'OfflineClient', output: dir)
  source = File.read(Dir[File.join(dir, '*.rb')].fetch(0))
  raise unless source.include?('def async_read(') && source.include?('def submit_save(')
end

puts 'PASS generated async'
