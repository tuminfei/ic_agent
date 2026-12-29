# frozen_string_literal: true

require_relative 'local'
require 'open3'

agent, id = LocalExample.connect
if ARGV.first == 'read'
  # The launcher supplies only a disposable loopback endpoint.
  reply = agent.wait_signed(STDIN.binmode.read, canister_id: id, sender: ARGV.fetch(1),
                           request_id: [ARGV.fetch(2)].pack('H*'))
  puts IcAgent::Candid.decode_bytes(reply).first.fetch('value')
else
  receipt = agent.submit_update(id, 'increment', IcAgent::Candid.encode([]))
  status = agent.sign_request_status(id, receipt.request_id)
  output, result = Open3.capture2(RbConfig.ruby, __FILE__, 'read', agent.get_principal.to_str,
                                 receipt.request_id.unpack1('H*').to_s, stdin_data: status.to_bytes, binmode: true)
  raise 'Recovery failed' unless result.success? && output == "1\n"
  puts 'PASS signed status in another process'
end
