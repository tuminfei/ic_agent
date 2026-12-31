# frozen_string_literal: true

require_relative '../public_fixture'

routes = IcAgent::RouteProvider.new(['https://a.example', 'https://b.example'])
raise unless routes.stats[:origins] == 2
routes.close
raise unless routes.stats[:closed]

puts 'PASS route shutdown'
