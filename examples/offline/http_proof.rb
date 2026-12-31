# frozen_string_literal: true

require_relative '../public_fixture'

# An uncertified response must never be used as a verified asset.
begin
  IcAgent::HttpCertification.verify_get(path: '/hello', status: 200, headers: {}, body: 'untrusted', canister_id: 'aaaaa-aa')
  raise 'Unverified response accepted'
rescue IcAgent::VerificationError
  # Retrieve a fresh certified response or fail the operation.
end

puts 'PASS http proof'
