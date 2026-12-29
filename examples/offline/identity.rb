# frozen_string_literal: true

require 'ic_agent'

identity = IcAgent::Identity.new
principal = identity.sender
account = IcAgent::Standards::Account.new(principal, subaccount: "\x00".b * 31 + "\x01".b)
raise 'Invalid account' unless account.owner == principal.to_str && account.subaccount&.bytesize == 32

puts "PASS account owner=#{account.owner}"
