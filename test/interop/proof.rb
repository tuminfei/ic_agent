# frozen_string_literal: true

require 'ic_agent'
require 'open3'
require 'json'
require_relative 'go_check'

key = SecureRandom.random_number(2**240) + 1
root = [IcAgent::BLS_DER_PREFIX + BLS.get_public_key(key, key_type: :g2).to_hex(compressed: true)].pack('H*')
now = Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)
js = ENV.fetch('IC_JS_PROOF', File.join(__dir__, 'js/proof.mjs'))
rust = ENV.fetch('IC_RUST_PROOF', File.join(__dir__, 'rust/target/debug/proof'))
{ fresh: 0, expired: -600, changed: 0 }.each do |name, seconds|
  time = LEB128.encode_unsigned(now + seconds * 10**9).string.b
  tree = [2, 'time'.b, [3, time]]
  msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(tree).unpack1('H*')
  sig = [BLS.sign(msg, key, sig_type: :g1).to_hex(compressed: true)].pack('H*')
  tree.last[1] = LEB128.encode_unsigned(now - 1).string.b if name == :changed
  cert = IcAgent::CBOR::Tagged.new(55_799, { 'tree' => tree, 'signature' => sig })
  actual = begin
    IcAgent::Certification.new(root).verify!(cert, 'aaaaa-aa')
  rescue IcAgent::VerificationError
    false
  end
  abort "Ruby mismatch #{name}" unless actual == (name == :fresh)
  input = JSON.generate([root.unpack1('H*'), IcAgent::CBOR.encode(cert).unpack1('H*'), nil])
  [['node', js], [rust]].each do |cmd|
    output, err, status = Open3.capture3(*cmd, stdin_data: input)
    abort err unless status.success?
    abort "#{cmd.first} mismatch #{name}" unless output.strip == actual.to_s
  end
  abort "Go mismatch #{name}" unless GoPeer.run(root: root.unpack1('H*'), cert: IcAgent::CBOR.encode(cert).unpack1('H*')) == actual.to_s
  puts "PASS Go, Ruby, JS, Rust certificate #{name} = #{actual}"
end

fixture = JSON.parse(File.read(File.join(__dir__, 'certificates.json')))
clock = fixture.fetch('time_ns')
root_hex = fixture.fetch('root')
checker = IcAgent::Certification.new([root_hex].pack('H*'), clock: -> { clock })
{ 'fresh' => true, 'expired' => false, 'changed' => false }.each do |name, expected|
  bytes = fixture.fetch('samples').fetch(name)
  cert = IcAgent::CBOR.decode([bytes].pack('H*'))
  actual = begin
    checker.verify!(cert, 'aaaaa-aa')
  rescue IcAgent::VerificationError
    false
  end
  abort "Archived Ruby mismatch #{name}" unless actual == expected

  [['node', js], [rust]].each do |cmd|
    output, _, status = Open3.capture3(*cmd, stdin_data: JSON.generate([root_hex, bytes, clock]))
    abort "Archived #{cmd.first} mismatch #{name}" unless status.success? && output.strip == expected.to_s
  end
  abort "Archived Go mismatch #{name}" unless GoPeer.run(root: root_hex, cert: bytes, clock: clock) == expected.to_s
  puts "PASS archived Go, Ruby, JS, Rust #{name} = #{expected}"
end
