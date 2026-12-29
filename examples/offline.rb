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

routes = IcAgent::RouteProvider.new(['https://a.example', 'https://b.example'])
begin
  client = IcAgent::Client.new(transport: routes, read_retries: 1)
  agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
  actor = IcAgent::Actor.new(agent, 'aaaaa-aa', 'service : {}', metadata: IcAgent::SystemState.did_metadata(agent))
  raise 'Explicit DID must take precedence' unless actor.did_source == :explicit
ensure
  routes.close
end

blob = IcAgent::Candid::BaseTypes.blob
wire = IcAgent::Candid.encode_bytes([{ type: blob, value: "abc".b }])
data = IcAgent::Candid.decode_bytes(wire, blob, blob_limit: 3).first.fetch('value')
raise 'Unexpected binary result' unless data == "abc".b
