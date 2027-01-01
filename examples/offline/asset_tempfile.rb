# frozen_string_literal: true

require_relative '../public_fixture'

require 'stringio'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1'))
gateway = IcAgent::HttpGateway.new(agent, canister_id: '2vxsx-fae')
out = StringIO.new(''.b)
begin
  gateway.download_to('/../unsafe', io: out, storage: :tempfile)
  raise 'Accepted unsafe path'
rescue ArgumentError
  raise unless out.string.empty?
end

puts 'PASS asset tempfile'
