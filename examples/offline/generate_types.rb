# frozen_string_literal: true

require_relative '../public_fixture'

require 'tmpdir'
Dir.mktmpdir do |dir|
  file = File.join(dir, 'echo.did')
  File.write(file, 'service : { echo : (text) -> (text) query }')
  IcAgent::Codegen.generate(file, name: 'Echo', output: dir)
  raise unless IcAgent::Codegen.generate(file, name: 'Echo', output: dir, check: true)
end

puts 'PASS generate types'
