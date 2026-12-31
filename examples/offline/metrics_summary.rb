# frozen_string_literal: true

require_relative '../public_fixture'

metrics = IcAgent::Metrics.new
IcAgent::Instrumentation.measure(metrics, :decode) { IcAgent::Candid.decode('4449444c0000') }
raise unless metrics.snapshot.fetch(:decode).fetch(:count) == 1

puts 'PASS metrics summary'
