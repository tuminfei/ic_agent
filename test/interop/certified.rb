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
session, chain, info = CertifiedSender.vector(now)
root = CertifiedSender.root.unpack1('H*')
[true, false].each do |valid|
  attrs = valid ? info['info'] : 'forged'.b
  fields = [chain['publicKey'], IcAgent::CBOR.encode(chain['delegations'].first), attrs, info['sig']]
  check(ARGV.fetch(0), fields.map { |s| s.unpack1('H*') } + [root], valid)
end
puts 'PASS Rust DelegatedIdentity and InfoAwareIdentity'
identity = IcAgent::CertifiedIdentity.new(session, chain, sender_info: info, root_key: CertifiedSender.root)
agent = IcAgent::Agent.new(identity, nil, nil, 240, CertifiedSender.root)
status = agent.sign_request_status('rrkah-fqaaa-aaaaa-aaaaq-cai', 'a'.b * 32)
out, result = Open3.capture2(ARGV.fetch(0), 'status', stdin_data: JSON.generate(status.to_bytes.unpack1('H*')))
abort 'ReadState ID mismatch' unless result.success? && out.strip == status.request_id.unpack1('H*')
puts 'PASS Rust certified ReadState ID'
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

JSON.parse(File.read(File.join(__dir__, 'site.json'))).each do |v|
  cert = CertifiedSender.certificate("\x04".b, [v.fetch('root')].pack('H*'), now)
  proof = "version=2, certificate=:#{Base64.strict_encode64(cert)}:, tree=:#{v.fetch('tree')}:, expr_path=:#{v.fetch('path')}:"
  fields = v.fetch('headers').merge('ic-certificate' => proof)
  path = v['status'] == 206 ? '/docs/' : '/'
  [v.fetch('body'), 'bad'].each do |body|
    input = [path, body.unpack1('H*'), fields.to_a, '04', root, now]
    out, status = Open3.capture2(ARGV.fetch(1), v.fetch('status').to_s, stdin_data: JSON.generate(input))
    abort "Static site mismatch #{path}" unless status.success? && out.strip == (body == v['body']).to_s
  end
end
puts 'PASS Rust static site 200 and 206'
