# frozen_string_literal: true

require 'ic_agent'

types = IcAgent::Candid::BaseTypes
schema = IcAgent::Interface.new('governance')
def replay(schema, name, type, value)
  wire = IcAgent::Candid.encode([{ type: type, value: value }])
  IcAgent::Candid.decode(wire, schema.signature(name).last).first.fetch('value')
end

proposal = %w[proposal_timestamp_seconds reward_event_round failed_timestamp_seconds reject_cost_e8s
              decided_timestamp_seconds executed_timestamp_seconds].to_h { |k| [k, types.nat64] }
proposal.merge!('topic' => types.int32, 'status' => types.int32, 'reward_status' => types.int32,
                'ballots' => types.vec(types.empty), 'id' => types.opt(types.record('id' => types.nat64)))
record = proposal.transform_values { 1 }.merge('id' => [{ 'id' => 12 }], 'ballots' => [])
data = replay(schema, 'get_proposal_info', types.opt(types.record(proposal)), [record]).first
abort 'Proposal mismatch' unless data['id'] == [{ 'id' => 12 }] && data['proposal'] == [] && data['topic'] == 1
puts 'PASS proposal detail and missing optional fields'

neuron = %w[dissolve_delay_seconds created_timestamp_seconds stake_e8s retrieved_at_timestamp_seconds
            age_seconds voting_power].to_h { |k| [k, types.nat64] }
neuron.merge!('recent_ballots' => types.vec(types.empty), 'state' => types.int32)
record = neuron.transform_values { 1 }.merge('stake_e8s' => 100_000_000, 'recent_ballots' => [])
variant = types.variant('Ok' => types.record(neuron))
data = replay(schema, 'get_neuron_info', variant, { 'Ok' => record }).fetch('Ok')
abort 'Neuron mismatch' unless data['stake_e8s'] == 100_000_000 && data['neuron_type'] == []
puts 'PASS neuron detail, integer stake, missing optional fields'

begin
  replay(schema, 'get_neuron_info', types.variant('Future' => types.null), { 'Future' => nil })
  abort 'Unknown variant accepted'
rescue IcAgent::ValueError => e
  raise unless e.message.include?('Unknown variant')
end
puts 'PASS unknown governance variant rejected without voting'
