# frozen_string_literal: true

require_relative '../public_fixture'

call = IcAgent::SignerCall.new(canister_id: 'rrkah-fqaaa-aaaaa-aaaaq-cai', sender: 'ryjl3-tyaaa-aaaaa-aaaba-cai',
                               method: 'example', arg: IcAgent::Candid.encode_bytes([]))
scope = { 'scope' => { 'method' => 'icrc49_call_canister' }, 'state' => 'granted' }
reply = { 'id' => call.permissions.fetch('id'), 'jsonrpc' => '2.0', 'result' => { 'scopes' => [scope] } }
raise unless call.request(reply).fetch('method') == 'icrc49_call_canister'

puts 'PASS wallet permission'
