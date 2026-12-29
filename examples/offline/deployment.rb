# frozen_string_literal: true

require 'ic_agent'
require 'tempfile'

# A synthetic Wasm custom section with repeated data. Plan only.
Tempfile.create(['demo', '.wasm']) do |file|
  file.binmode
  size = 3 << 20
  file.write("\0asm\x01\0\0\0\0".b + LEB128.encode_unsigned(size).string.b + "\0".b * size)
  file.flush
  agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
  plan = IcAgent::Deployment.new(agent, 'aaaaa-aa').plan(file.path)
  confirmed = [plan.hashes.first]
  missing = plan.hashes.uniq - confirmed
  raise 'Unexpected upload set' unless plan.hashes.size == 4 && missing.size == 2

  puts 'PASS 4 chunks, 2 missing'
end
