# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(deposit_sol_status: { 'NotFound' => nil })
bridge = catalog.bridges.for_asset(catalog.assets.fetch('ckSOL'))
raise unless bridge.deposit_status(3).key?('NotFound')

puts 'PASS deposit status only, no withdrawal update'
