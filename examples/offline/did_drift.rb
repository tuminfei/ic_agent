# frozen_string_literal: true

require_relative '../public_fixture'

require 'tmpdir'
Dir.mktmpdir do |dir|
  old = File.join(dir, 'old.did')
  current = File.join(dir, 'current.did')
  File.write(old, 'service : { get : () -> (nat) query }')
  File.write(current, 'service : { get : () -> (text) query }')
  raise unless IcAgent::Codegen.diff(old, current)[:changed] == ['get']
end

puts 'PASS did drift'
