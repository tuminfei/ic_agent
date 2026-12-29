# frozen_string_literal: true

require_relative 'local'

agent, id = LocalExample.connect
args = IcAgent::Candid.encode([])
read = -> { agent.query_raw(id, 'get', args).first.fetch('value') }
before = read.call
receipt = agent.submit_update(id, 'increment', args)
# Resume with the original identity and route. Do not submit a second time.
resumed = agent.resume_update(id, receipt.request_id)
2.times { raise 'Unexpected reply' unless resumed.wait.first.fetch('value') == before + 1 }
raise 'Duplicate increment' unless read.call == before + 1

puts 'PASS one increment, two waits'
