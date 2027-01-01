# frozen_string_literal: true

require_relative '../public_fixture'

call = IcAgent::SignerCall.new(canister_id: 'rrkah-fqaaa-aaaaa-aaaaq-cai', sender: 'ryjl3-tyaaa-aaaaa-aaaba-cai',
                               method: 'example', arg: IcAgent::Candid.encode_bytes([]))
grant = call.request_permissions
raise unless grant.dig('params', 'scopes') == [{ 'method' => 'icrc49_call_canister' }]
raise if grant['id'] == call.permissions['id']

puts 'PASS wallet scope'
