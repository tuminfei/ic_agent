# frozen_string_literal: true

# Disposable local identity and recovery key arrive through a pipe only.
require 'ic_agent'
port = Integer(ARGV.fetch(0))
abort unless port.between?(1, 65_535)
client = IcAgent::Client.new("http://127.0.0.1:#{port}")
identity = IcAgent::Identity.new(STDIN.read(32).unpack1('H*'))
key = STDIN.read(32)
root = STDIN.read
abort if root.empty? || root == IcAgent::IC_ROOT_KEY
actor = IcAgent::Actor.new(IcAgent::Agent.new(identity, client, nil, 240, root),
                           ARGV.fetch(1), File.read(File.join(__dir__, 'counter.did')))
store = IcAgent::FileRecovery.new(directory: ARGV.fetch(2), operation: 'inc', network: 'pic', key: key)
original = client.method(:submit)
client.define_singleton_method(:submit) do |*arguments|
  original.call(*arguments)
  exit! 42 # terminate before returning the accepted response to the application
end
actor.submit_update(:increment, recovery_store: store)
abort 'Failed to simulate process exit'
