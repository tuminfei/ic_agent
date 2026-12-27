# frozen_string_literal: true

require 'ic_agent'
require 'open3'
require 'json'

# Generate disposable keys and pass them over anonymous pipes only.
%w[ed25519 secp256k1].each do |type|
  identity = IcAgent::Identity.new('', type)
  arg = IcAgent::Candid.encode([{ type: IcAgent::Candid::BaseTypes.text, value: '测试' }])
  message = 'ic-agent-ruby-fixture'.b
  input = JSON.generate(type: type, key: identity.privkey, arg: arg)
  js, _, status = Open3.capture3('node', ENV.fetch('IC_JS_CHECK', File.join(__dir__, 'js/check.mjs')), stdin_data: input)
  abort 'JS failed' unless status.success?
  result = JSON.parse(js)
  abort 'JS principal mismatch' unless result['sender'] == identity.sender.to_s
  abort 'JS signature mismatch' unless identity.verify(message, [result['signature']].pack('H*'))
  abort 'JS Candid mismatch' unless IcAgent::Candid.decode(result['arg']).first['value'] == '测试'
  req = { 'request_type' => 'query', 'sender' => identity.sender.bytes, 'ingress_expiry' => 127, 'arg' => [arg].pack('H*') }
  abort 'JS request ID mismatch' unless IcAgent::Utils.to_request_id(req).unpack1('H*') == result['requestId']
  puts "PASS JS #{type}: sender, signature, request ID, bidirectional Candid"

  rust = ENV.fetch('IC_RUST_CHECK', File.join(__dir__, 'rust/target/debug/ic-agent-ruby-check'))
  output, _, status = Open3.capture3(rust, type, arg, stdin_data: identity.to_pem)
  abort 'Rust failed' unless status.success?
  sender, signature, request_id, encoded = output.lines.map(&:strip)
  abort 'Rust principal mismatch' unless sender == identity.sender.to_s
  abort 'Rust signature mismatch' unless identity.verify(message, [signature].pack('H*'))
  abort 'Rust request ID mismatch' unless request_id == result.fetch('requestId')
  abort 'Rust Candid mismatch' unless IcAgent::Candid.decode(encoded).first['value'] == '测试'
  puts "PASS Rust #{type}: PKCS#8, sender, signature, request ID, bidirectional Candid"
end
