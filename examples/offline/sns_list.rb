# frozen_string_literal: true

require_relative '../public_fixture'

snses = PublicFixture.catalog(list_deployed_snses: { 'instances' => Array.new(0, 0) }).deployed_snses
raise unless snses.empty?

puts 'PASS sns list'
