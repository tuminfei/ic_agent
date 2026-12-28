# frozen_string_literal: true

require 'ic_agent'

principal = IcAgent::Principal.from_str('2vxsx-fae')
account = IcAgent::Standards::Account.new(principal, subaccount: "\x00".b * 32)
raise 'Unexpected account' unless account.owner == '2vxsx-fae'

bytes = IcAgent::Candid.encode_bytes([])
raise 'Expected an empty argument list' unless IcAgent::Candid.decode_bytes(bytes).empty?

operation, = IcAgent::Interface.new('ICRC-1').signature('icrc1_balance_of')
raise 'Expected a balance query' unless operation == :query_raw

puts "owner=#{account.owner} empty_args=#{bytes.unpack1('H*')} operation=#{operation}"
