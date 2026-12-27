# frozen_string_literal: true

require 'ic_agent'
require 'digest'

if ARGV.include?('--installed')
  root = Gem.loaded_specs.fetch('ic_agent').full_gem_path
  abort 'Unexpected SDK source' unless $LOADED_FEATURES.include?(File.join(root, 'lib/ic_agent.rb'))
  abort 'Development dependency loaded' if Gem.loaded_specs.keys.intersect?(%w[pry rspec rspec-core])
end

bytes = "\x00\x80\xff".b
abort 'CBOR bytes' unless CBOR.encode(bytes) == "\x43".b + bytes && CBOR.decode("\x43".b + bytes) == bytes
principal = IcAgent::Principal.from_str('2vxsx-fae')
abort 'Principal' unless principal.bytes == "\x04".b && principal.to_str == '2vxsx-fae'
# Public deterministic test input, never used for network operations.
identity = IcAgent::Identity.new(Digest::SHA256.hexdigest('ic_agent disposable installation fixture'))
key, signature = identity.sign(bytes)
abort 'Ed25519' unless identity.verify(bytes, signature)
puts "fixture=#{Digest::SHA256.hexdigest(key + signature + principal.bytes + CBOR.encode(bytes))}"
