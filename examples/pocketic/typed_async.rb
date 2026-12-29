# frozen_string_literal: true

require_relative 'local'

agent, id = LocalExample.connect
actor = IcAgent::Actor.new(agent, id, 'service : { get : () -> (nat) query }')
pool = IcAgent::QueryPool.new(concurrency: 2, capacity: 4)
begin
  handle = actor.query_async(:get, pool: pool)
  raise 'Wrong counter' unless handle.value(timeout: 20) == actor.invoke(:get)
  puts 'PASS typed asynchronous read'
ensure
  raise 'Workers still active' unless pool.close
end
