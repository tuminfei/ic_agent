# frozen_string_literal: true

require_relative '../public_fixture'

did = (' ' * 40_000) + 'service : { read : () -> (nat) query }'
actors = %w[aaaaa-aa 2vxsx-fae].map { |id| IcAgent::Actor.new(nil, id, did) }
raise unless actors.all? { |actor| actor.respond_to?(:read) } && actors.uniq.size == 2

puts 'PASS compiled actor'
