# frozen_string_literal: true

require_relative '../public_fixture'

require 'tmpdir'
Dir.mktmpdir do |dir|
  file = File.join(dir, 'service.did')
  File.write(file, 'service : { read : (nat) -> (nat) query }')
  raise unless IcAgent::Codegen.describe(file).keys == ['read']
end

puts 'PASS did inventory'
