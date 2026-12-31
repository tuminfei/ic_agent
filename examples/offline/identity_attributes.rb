# frozen_string_literal: true

require_relative '../public_fixture'

begin
  IcAgent::CertifiedIdentity.new(IcAgent::Identity.anonymous, {}, sender_info: { 'info' => 'unverified'.b })
  raise 'untrusted identity accepted'
rescue IcAgent::VerificationError
  # Obtain the complete delegation and a certified sender proof.
end

puts 'PASS identity attributes'
