# frozen_string_literal: true

require_relative 'local'

agent, id = LocalExample.connect
pool = IcAgent::QueryPool.new(concurrency: 2, capacity: 4)
begin
  args = IcAgent::Candid.encode([])
  read = agent.query_async(id, 'get', args, pool: pool)
  stop = IcAgent::CallOptions.new(cancelled: -> { true })
  cancelled = agent.query_async(id, 'get', args, pool: pool, options: stop)
  raise 'Wrong counter' unless read.value(timeout: 20).first.fetch('value').zero?

  begin
    cancelled.value
    raise 'Expected cancellation'
  rescue IcAgent::TimeoutError
    puts 'PASS read and cancellation'
  end
ensure
  raise 'Pool still busy' unless pool.close
end
