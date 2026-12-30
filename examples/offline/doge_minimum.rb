# frozen_string_literal: true

require_relative '../public_fixture'

error = { 'Err' => { 'AmountTooLow' => { 'min_amount' => 1000 } } }
catalog = PublicFixture.catalog(get_minter_info: {}, icrc1_fee: 1, estimate_withdrawal_fee: error)
bridge = catalog.bridges.for_asset(catalog.assets.fetch('ckDOGE'))
plan = bridge.preview_withdrawal(amount: 1, recipient: 'D5EQRCnPMXmRvUoZwC7gu7fYspean3PQ9a')
raise unless plan[:estimated_bridge_fee].nil? && plan.dig(:fees, 'Err', 'AmountTooLow', 'min_amount') == 1000

puts 'PASS preserve Dogecoin minimum without guessing a fee'
