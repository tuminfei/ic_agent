# frozen_string_literal: true

require_relative '../../spec/support/offline'
Offline.verify!
require 'ic_agent'
require_relative '../../spec/support/certified_sender'
require 'open3'
require 'json'

def check(binary, input, expected)
  out, status = Open3.capture2(binary, stdin_data: JSON.generate(input))
  abort 'Independent verification mismatch' unless status.success? && out.strip == expected.to_s
end

now = Time.now.to_i * 10**9
_, chain, info = CertifiedSender.vector(now)
root = CertifiedSender.root.unpack1('H*')
[true, false].each do |valid|
  attrs = valid ? info['info'] : 'forged'.b
  fields = [chain['publicKey'], IcAgent::CBOR.encode(chain['delegations'].first), attrs, info['sig']]
  check(ARGV.fetch(0), fields.map { |s| s.unpack1('H*') } + [root], valid)
end
puts 'PASS Rust DelegatedIdentity and InfoAwareIdentity'
v = JSON.parse(File.read(File.join(__dir__, 'http_v2.json')))
cert = CertifiedSender.certificate("\x04".b, [v.fetch('root')].pack('H*'), now)
proof = "certificate=:#{Base64.strict_encode64(cert)}:, tree=:#{v.fetch('tree')}:, expr_path=:#{v.fetch('path')}:, version=2"
headers = { 'IC-Certificate' => proof, 'IC-CertificateExpression' => v.fetch('expression'), 'Content-Type' => 'text/plain' }
[['/hello', 'hello', true], ['/hello', 'other', false], ['/other', 'hello', false]].each do |path, body, valid|
  check(ARGV.fetch(1), [path, body.unpack1('H*'), headers.to_a, '04', root, now], valid)
end
puts 'PASS Rust HTTP V2'
%w[exact fallback].each do |profile|
  fixture = JSON.parse(File.read(File.join(__dir__, "http_#{profile}.json")))
  cert = CertifiedSender.certificate("\x04".b, [fixture.fetch('root')].pack('H*'), now)
  proof = "certificate=:#{Base64.strict_encode64(cert)}:, tree=:#{fixture.fetch('tree')}:, expr_path=:#{fixture.fetch('path')}:, version=2"
  fields = headers.merge('IC-Certificate' => proof, 'IC-CertificateExpression' => fixture.fetch('expression'))
  %w[en fr].each do |language|
    path = "/hello?lang=#{language}"
    check(ARGV.fetch(1), [path, 'hello'.unpack1('H*'), fields.to_a, '04', root, now], language == 'en')
  end
  puts "PASS Rust #{profile}"
end
