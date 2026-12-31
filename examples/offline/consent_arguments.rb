# frozen_string_literal: true

require_relative '../public_fixture'

call = IcAgent::SignerCall.new(canister_id: 'rrkah-fqaaa-aaaaa-aaaaq-cai', sender: 'ryjl3-tyaaa-aaaaa-aaaba-cai',
                               method: 'example', arg: IcAgent::Candid.encode_bytes([]))
args = call.consent_arguments(language: 'en')
raise unless args.fetch('method') == 'example'

puts 'PASS consent arguments'
