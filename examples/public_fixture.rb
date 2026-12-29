# frozen_string_literal: true

require 'ic_agent'

# Synthetic query responses for offline walkthroughs. No update adapter.
module PublicFixture
  def self.catalog(**responses)
    reader = Object.new
    reader.define_singleton_method(:query_raw) do |_id, method, _hex, _types, _route|
      [{ 'value' => responses.fetch(method.to_sym) }]
    end
    IcAgent::PublicCanisters.new(reader, network: :ic)
  end

  def self.account
    IcAgent::Standards::Account.new('2vxsx-fae')
  end
end
