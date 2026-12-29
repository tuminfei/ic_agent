# frozen_string_literal: true

require_relative 'local'
require 'digest'

agent, id = LocalExample.connect
args = IcAgent::Candid.encode_bytes([])
# This step works offline. Only the submission below contacts PocketIC.
signed = agent.sign_query(id, 'get', args)
# In separate processes, transfer the expected fields over a trusted channel.
reply = agent.query_signed(signed.to_bytes, canister_id: id, method_name: 'get', sender: agent.get_principal.to_str,
                           argument_hash: Digest::SHA256.digest(args), request_id: signed.request_id)
raise 'Wrong counter' unless IcAgent::Candid.decode_bytes(reply).first.fetch('value').zero?

puts 'PASS offline signing and verified query'
