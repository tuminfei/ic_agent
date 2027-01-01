# frozen_string_literal: true

require_relative '../public_fixture'

call = IcAgent::SignerCall.new(canister_id: 'rrkah-fqaaa-aaaaa-aaaaq-cai', sender: 'ryjl3-tyaaa-aaaaa-aaaba-cai',
                               method: 'example', arg: IcAgent::Candid.encode_bytes([]))
approval = call.approve { |preview| preview[:method] == 'example' }
approval.close
begin
  approval.request(call.permissions)
  raise 'Revoked permission used'
rescue IcAgent::VerificationError
  # Ask for a new approval after the user reconnects.
end

puts 'PASS wallet revoke'
