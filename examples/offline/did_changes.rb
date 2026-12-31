# frozen_string_literal: true

require_relative '../public_fixture'

require 'tmpdir'
Dir.mktmpdir do |dir|
  file = File.join(dir, 'service.did')
  File.write(file, 'service : { read : (nat) -> (nat) query }')
  other = File.join(dir, 'next.did')
  File.write(other, 'service : { read : (text) -> (nat) query }')
  raise unless IcAgent::Codegen.diff(file, other)[:changed] == ['read']
end

puts 'PASS did changes'
