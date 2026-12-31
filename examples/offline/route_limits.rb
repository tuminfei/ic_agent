# frozen_string_literal: true

require_relative '../public_fixture'

routes = IcAgent::RouteProvider.new(['https://example.org'], strategy: :latency, max_concurrency: 8, per_origin: 4)
raise unless routes.stats[:active] == 0
routes.close

puts 'PASS route limits'
