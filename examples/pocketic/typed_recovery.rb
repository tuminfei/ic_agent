# frozen_string_literal: true

require_relative 'local'
require 'open3'

agent, id = LocalExample.connect
# Both processes use the same anonymous sender on the disposable test instance.
agent.identity = IcAgent::Identity.anonymous
actor = IcAgent::Actor.new(agent, id, 'service : { increment : () -> (nat); get : () -> (nat) query }')
if ARGV.first == 'resume'
  puts actor.resume_update(:increment, request_id: [ARGV.fetch(1)].pack('H*')).wait.first
else
  receipt = actor.submit_update(:increment)
  output, result = Open3.capture2(RbConfig.ruby, __FILE__, 'resume', receipt.request_id.unpack1('H*').to_s)
  raise 'Recovery failed' unless result.success? && output == "1\n" && actor.invoke(:get) == [1]

  puts 'PASS typed recovery in a second process'
end
