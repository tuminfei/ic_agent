# frozen_string_literal: true

# Run each size in a separate process under /usr/bin/time -l on macOS.
require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'
require 'tempfile'

size = Integer(ARGV.fetch(0))
abort 'Expected 1..99 MiB' unless size.between?(1, 99)
agent = IcAgent::Agent.new(IcAgent::Identity.new, Object.new)
Tempfile.create('wasm') do |io|
  io.binmode
  io.write([0, 97, 115, 109, 1, 0, 0, 0, 0].pack('C*'))
  io.write(LEB128.encode_unsigned(size << 20).string.b)
  block = [0].pack('C') * 65_536
  (size * 16).times { io.write(block) }
  io.flush
  plan = IcAgent::Deployment.new(agent, '2vxsx-fae').plan(io.path)
  abort 'Invalid plan' unless plan.hashes.size == size + 1 && plan.module_hash == Digest::SHA256.file(io.path).digest

  puts "PASS #{size} MiB preflight"
end
