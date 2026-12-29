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

wire, _, status = Open3.capture3(ARGV.fetch(0), 'status', stdin_data: identity.to_pem, binmode: true)
abort 'Rust status signing failed' unless status.success?
IcAgent::SignedStatus.new(wire, canister_id: IcAgent::Principal.new(bytes: "\x01".b).to_str,
                                sender: identity.sender.to_str, request_id: "\x07".b * 32)
puts 'PASS Rust signed request status'

wire, _, status = Open3.capture3(ARGV.fetch(0), 'update', stdin_data: identity.to_pem, binmode: true)
abort 'Rust update signing failed' unless status.success?
IcAgent::SignedUpdate.new(wire.byteslice(32..), canister_id: IcAgent::Principal.new(bytes: "\x01".b).to_str,
                          sender: identity.sender.to_str, request_id: wire.byteslice(0, 32),
                          method_name: 'echo', argument_hash: Digest::SHA256.digest(arg))
puts 'PASS Rust signed update and independent request ID'
