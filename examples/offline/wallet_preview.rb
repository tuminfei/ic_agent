# frozen_string_literal: true

require_relative '../public_fixture'

call = IcAgent::SignerCall.new(canister_id: '2vxsx-fae', sender: 'rrkah-fqaaa-aaaaa-aaaaq-cai',
                               method: 'go', arg: "DIDL\x00\x00".b)
raise unless call.preview[:bytes] == 6
# This walkthrough never grants permission or dispatches a call.
raise if call.preview.key?(:arg)

puts 'PASS wallet preview'
