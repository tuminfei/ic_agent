# frozen_string_literal: true

require_relative '../public_fixture'

rows = [{ 'id' => [{ 'id' => 5 }] }]
catalog = PublicFixture.catalog(list_proposals: { 'proposal_info' => rows })
raise unless catalog.proposals(before: 6, limit: 1, statuses: [1]) == rows

puts 'PASS nns page'
