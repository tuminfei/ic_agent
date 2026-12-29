# frozen_string_literal: true

require_relative 'local'
require 'tmpdir'

signer, id = LocalExample.connect
relay, = LocalExample.connect
args = IcAgent::Candid.encode_bytes([])
request = signer.sign_update(id, 'increment', args)
# This disposable example uses a fresh counter. Keep production records on durable storage.
Dir.mktmpdir do |dir|
  path = File.join(dir, 'increment')
  outcome = relay.submit_signed_update(request.to_bytes, checkpoint: path, sender: signer.get_principal.to_str,
                                       canister_id: id, method_name: 'increment', request_id: request.request_id,
                                       argument_hash: Digest::SHA256.digest(args))
  status = signer.sign_request_status(id, outcome.request_id)
  reply = outcome.reply || relay.wait_signed(status.to_bytes, **relay.signed_status_options(path))
  raise 'Wrong reply' unless IcAgent::Candid.decode_bytes(reply).first.fetch('value') == 1
  puts 'PASS signed update submitted once'
end
