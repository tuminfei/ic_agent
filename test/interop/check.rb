# frozen_string_literal: true

require 'ic_agent'
require 'open3'
require 'json'
require_relative 'go_check'

# Generate disposable keys and pass them over anonymous pipes only.
# Public outputs agreed by JS and Rust from disposable, offline-only inputs.
vectors = {
  'ed25519' => %w[hzxhx-w7xkl-qe3f3-dsbww-hyz7f-rvln7-ba5kx-mmkjc-2txwr-g3rrj-7qe
                  9fc18f5a4a1bc08a350a878bf731073bf52a09c855b6238b9ee51b7c23d46100],
  'secp256k1' => %w[g3oeq-7jrmy-lmrzg-sqzvs-czri3-v2got-fhcbw-vqabx-edusa-fgh3d-pqe
                    dc4aaec9401c0f59bbb181e599ee27d0d84d19c7e9717fb5ab9c06703bf7baad]
}
vectors.each do |type, expected|
  identity = IcAgent::Identity.new(Digest::SHA256.hexdigest("ic-agent offline fixture v1 #{type}"), type)
  arg = IcAgent::Candid.encode([{ type: IcAgent::Candid::BaseTypes.text, value: '测试' }])
  message = 'ic-agent-ruby-fixture'.b
  signature_hex = identity.sign(message).last.unpack1('H*')
  input = JSON.generate(ruby: signature_hex, type: type, key: identity.privkey, arg: arg)
  js, _, status = Open3.capture3('node', ENV.fetch('IC_JS_CHECK', File.join(__dir__, 'js/check.mjs')), stdin_data: input)
  abort 'JS failed' unless status.success?
  result = JSON.parse(js)
  abort 'JS principal mismatch' unless result['sender'] == identity.sender.to_s
  abort 'JS signature mismatch' unless identity.verify(message, [result['signature']].pack('H*'))
  abort 'JS Candid mismatch' unless IcAgent::Candid.decode(result['arg']).first['value'] == '测试'
  req = { 'request_type' => 'query', 'sender' => identity.sender.bytes, 'ingress_expiry' => 127, 'arg' => [arg].pack('H*') }
  abort 'JS request ID mismatch' unless IcAgent::Utils.to_request_id(req).unpack1('H*') == result['requestId']
  abort 'Public vector mismatch' unless result.values_at('sender', 'requestId') == expected
  puts "PASS JS #{type}: sender, signature, request ID, bidirectional Candid"

  rust = ENV.fetch('IC_RUST_CHECK', File.join(__dir__, 'rust/target/debug/ic-agent-ruby-check'))
  output, _, status = Open3.capture3(rust, type, arg, stdin_data: signature_hex + "\n" + identity.to_pem)
  abort 'Rust failed' unless status.success?
  sender, signature, request_id, encoded = output.lines.map(&:strip)
  abort 'Rust principal mismatch' unless sender == identity.sender.to_s
  abort 'Rust signature mismatch' unless identity.verify(message, [signature].pack('H*'))
  abort 'Rust request ID mismatch' unless request_id == result.fetch('requestId')
  abort 'Rust Candid mismatch' unless IcAgent::Candid.decode(encoded).first['value'] == '测试'
  puts "PASS Rust #{type}: PKCS#8, sender, signature, request ID, bidirectional Candid"
  GoPeer.identity(type, identity, arg, signature_hex, expected)
end

# Fresh P-256 material for the Rust and Go peers only. Compare all three
# implementations directly without recording the private key or signature.
identity = IcAgent::Identity.new('', 'p256')
arg = IcAgent::Candid.encode([{ type: IcAgent::Candid::BaseTypes.text, value: '测试' }])
req = { 'request_type' => 'query', 'sender' => identity.sender.bytes, 'ingress_expiry' => 127, 'arg' => [arg].pack('H*') }
message = 'ic-agent-ruby-fixture'.b
signature = identity.sign(message).last.unpack1('H*')
rust = ENV.fetch('IC_RUST_CHECK', File.join(__dir__, 'rust/target/debug/ic-agent-ruby-check'))
output, _, status = Open3.capture3(rust, 'p256', arg, stdin_data: signature + "\n" + identity.to_pem)
abort 'Rust P-256 fixture failed' unless status.success?
sender, signed, request, encoded, public_key = output.lines.map(&:strip)
abort 'P-256 DER mismatch' unless public_key == identity.der_pubkey.unpack1('H*')
abort 'P-256 principal mismatch' unless sender == identity.sender.to_str
abort 'P-256 request mismatch' unless request == IcAgent::Utils.to_request_id(req).unpack1('H*')
abort 'P-256 response mismatch' unless encoded == arg && identity.verify(message, [signed].pack('H*'))
puts 'PASS Rust P-256 sender, request ID, signatures and Candid'
GoPeer.identity('p256', identity, arg, signature, [sender, request])
GoPeer.vectors
