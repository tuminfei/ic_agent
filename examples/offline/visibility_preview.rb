# frozen_string_literal: true

require_relative '../public_fixture'

before = { 'status_visibility' => { 'public' => nil } }
changes = IcAgent::Standards::Management.settings_diff(before, 'status_visibility' => { 'controllers' => nil })
raise unless changes.key?('status_visibility')

puts 'PASS visibility preview'
