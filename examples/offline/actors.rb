# frozen_string_literal: true

require 'ic_agent'

# Echo the typed input without any network access.
adapter = Object.new
adapter.define_singleton_method(:query_raw) do |_id, _method, hex, types, _route|
  IcAgent::Candid.decode(hex, types)
end

id = 'aaaaa-aa'
text = IcAgent::Actor.new(adapter, id, 'service : { echo : (text) -> (text) query }')
number = IcAgent::Actor.new(adapter, id, 'service : { echo : (nat) -> (nat) query }')
raise 'Mixed signatures' unless text.invoke('echo', '42') == ['42'] && number.invoke('echo', 42) == [42]

begin
  IcAgent::Actor.new(adapter, id, '')
  raise 'Unexpected DID fallback'
rescue IcAgent::ValueError
  puts 'PASS isolated Actors and explicit DID validation'
end
