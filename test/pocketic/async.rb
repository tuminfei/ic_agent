# frozen_string_literal: true

module AsyncCheck
  def self.run(agent, id, args)
    pool = IcAgent::QueryPool.new(concurrency: 2, capacity: 8)
    requests = Array.new(4) { [id, 'get', args] }
    baseline = agent.query_many(requests, concurrency: 2)
    handles = requests.map { |params| agent.query_async(*params, pool: pool) }
    actual = handles.map(&:value)
    abort 'Async response differs' unless actual == baseline.map(&:value) && actual.all? { |r| r.first.fetch('value') == 0 }
    actor = IcAgent::Actor.new(agent, id, File.read(File.join(__dir__, 'counter.did')))
    typed = requests.map { actor.query_async(:get, pool: pool) }
    abort 'Async actor mismatch' unless typed.map(&:value) == Array.new(4, [0])
    puts 'PASS signed async queries and batch parity'
  ensure
    abort 'Async shutdown timeout' unless pool&.close
  end
end
