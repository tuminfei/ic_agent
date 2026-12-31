# frozen_string_literal: true

require_relative '../public_fixture'

policy = IcAgent::AgentConfig.new(max_concurrency: 6, per_origin: 2, delegation_age: 3600)
policy.open(IcAgent::Identity.anonymous) do |agent|
  raise unless agent.verify_query_signatures?
end

puts 'PASS agent policy'
