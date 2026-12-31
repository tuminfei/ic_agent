# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(list_proposals: { 'proposal_info' => [{ 'id' => [{ 'id' => 9 }] }] })
cursor = catalog.each_proposal(max_pages: 1) { |proposal| raise if proposal.fetch('id').empty? }
raise unless cursor == 9

puts 'PASS governance cursor'
