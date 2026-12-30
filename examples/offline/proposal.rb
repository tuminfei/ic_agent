# frozen_string_literal: true

require_relative '../public_fixture'

catalog = PublicFixture.catalog(get_proposal_info: [{ 'id' => [{ 'id' => 7 }] }])
raise unless catalog.proposal_info(7)&.fetch('id')&.first&.fetch('id') == 7
raise unless PublicFixture.catalog(get_proposal_info: []).proposal_info(8).nil?

puts 'PASS proposal read and missing proposal'
