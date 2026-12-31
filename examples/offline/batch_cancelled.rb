# frozen_string_literal: true

require 'ic_agent'

agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new('http://127.0.0.1:1'))
pool = IcAgent::QueryPool.new(concurrency: 1)
begin
  options = IcAgent::CallOptions.new(timeout: 1, cancelled: -> { true })
  handle = agent.query_async('2vxsx-fae', 'get', '4449444c0000', pool: pool, options: options)
  result = IcAgent::QueryPool.gather([handle], timeout: 1)
  raise unless result.first.fetch(:error).is_a?(IcAgent::TimeoutError)
ensure
  pool.close
end
puts 'PASS cancelled batch'
