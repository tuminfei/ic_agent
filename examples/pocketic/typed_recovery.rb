# frozen_string_literal: true

require_relative 'local'
require 'open3'

agent, id = LocalExample.connect
# Both processes use the same anonymous sender on the disposable test instance.
agent.identity = IcAgent::Identity.anonymous
actor = IcAgent::Actor.new(agent, id, 'service : { increment : () -> (nat); get : () -> (nat) query }')
# Disposable demo key. Production workers retrieve a dedicated key from protected storage.
key = Digest::SHA256.digest('disposable loopback only')
if ARGV.first == 'resume'
  puts actor.restore_update(:increment, record: STDIN.read, key: key).wait.first
else
  receipt = actor.submit_update(:increment)
  output, result = Open3.capture2(RbConfig.ruby, __FILE__, 'resume', stdin_data: receipt.recovery_record(key: key))
  raise 'Recovery failed' unless result.success? && output == "1\n" && actor.invoke(:get) == [1]

  puts 'PASS typed recovery in a second process'
end
