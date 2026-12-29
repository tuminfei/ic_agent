# frozen_string_literal: true

require 'ic_agent'
require 'open3'

identity = IcAgent::Identity.new
wire, _, status = Open3.capture3(ARGV.fetch(0), stdin_data: identity.to_pem, binmode: true)
abort 'Rust query signing failed' unless status.success?
decoded = IcAgent::CBOR.decode(wire)
decoded = decoded.value if decoded.is_a?(IcAgent::CBOR::Tagged)
content = decoded.fetch('content')
abort 'Missing Rust nonce' unless content['nonce']&.bytesize&.positive?
arg = [JSON.parse(File.read(File.join(__dir__, 'portable.json'))).fetch('unicode').first].pack('H*')
IcAgent::SignedQuery.new(wire, canister_id: IcAgent::Principal.new(bytes: "\x01".b).to_str, method_name: 'echo',
                               sender: identity.sender.to_str, argument_hash: Digest::SHA256.digest(arg),
                               request_id: IcAgent::Utils.to_request_id(content))
puts 'PASS Rust signed query with nonce'
