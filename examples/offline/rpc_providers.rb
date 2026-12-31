# frozen_string_literal: true

require_relative '../public_fixture'

directory = PublicFixture.catalog(getProviders: [])
# Empty discovery does not authorize fallback to a paid RPC.
raise unless directory.rpc_providers(:evm).empty? && directory.rpc_providers(:solana).empty?

puts 'PASS rpc providers'
