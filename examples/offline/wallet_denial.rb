# frozen_string_literal: true

require_relative '../public_fixture'

call = IcAgent::SignerCall.new(canister_id: 'rrkah-fqaaa-aaaaa-aaaaq-cai', sender: 'ryjl3-tyaaa-aaaaa-aaaba-cai',
                               method: 'example', arg: IcAgent::Candid.encode_bytes([]))
# @type var scopes: Array[Hash[String, untyped]]
scopes = []
reply = { 'jsonrpc' => '2.0', 'id' => call.permissions.fetch('id'), 'result' => { 'scopes' => scopes } }
raise if call.call_permitted?(reply)

puts 'PASS wallet denial'
