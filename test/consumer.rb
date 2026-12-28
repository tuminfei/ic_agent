# frozen_string_literal: true

require 'ic_agent'
require 'json'
fixture = JSON.parse(File.read(ARGV.fetch(0)))
spec = Gem.loaded_specs.fetch('ic_agent')
abort 'Wrong package' unless spec.version.to_s == ARGV.fetch(1)
abort 'SDK loaded from checkout' unless $LOADED_FEATURES.include?(File.join(spec.full_gem_path, 'lib/ic_agent.rb'))
fixture.fetch('principals').each do |name, hex|
  principal = IcAgent::Principal.from_str(name)
  abort 'Principal mismatch' unless principal.bytes.unpack1('H*') == hex && principal.to_str == name
end
fixture.fetch('candid').each do |name, value, hex|
  type = IcAgent::Candid::BaseTypes.public_send(name)
  abort 'Encode mismatch' unless IcAgent::Candid.encode([{ type: type, value: value }]) == hex
  abort 'Decode mismatch' unless IcAgent::Candid.decode(hex).first.fetch('value') == value
end
puts "PASS #{RUBY_DESCRIPTION} ic_agent #{spec.version} legacy principal and Candid samples"
