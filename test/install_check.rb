# frozen_string_literal: true

require 'ic_agent'
require 'digest'

if ARGV.include?('--installed')
  root = Gem.loaded_specs.fetch('ic_agent').full_gem_path
  abort 'Unexpected SDK source' unless $LOADED_FEATURES.include?(File.join(root, 'lib/ic_agent.rb'))
  abort 'Development dependency loaded' if Gem.loaded_specs.keys.intersect?(%w[pry rspec rspec-core])
end

actor = IcAgent::Actor.new(Object.new, 'offline', 'service:{ "get-name":(nat,text)->(text) query }')
abort 'Packaged DID parser' unless actor.respond_to?('get-name') && actor.did_source == :explicit
abort 'Unexpected grammar dependency' if Gem.loaded_specs.keys.intersect?(%w[treetop polyglot rubytree])

bytes = "\x00\x80\xff".b
abort 'CBOR bytes' unless IcAgent::CBOR.encode(bytes) == "\x43".b + bytes && IcAgent::CBOR.decode("\x43".b + bytes) == bytes
principal = IcAgent::Principal.from_str('2vxsx-fae')
abort 'Principal' unless principal.bytes == "\x04".b && principal.to_str == '2vxsx-fae'
# Public deterministic test input, never used for network operations.
identity = IcAgent::Identity.new(Digest::SHA256.hexdigest('ic_agent disposable installation fixture'))
key, signature = identity.sign(bytes)
abort 'Ed25519' unless identity.verify(bytes, signature)
digest = Digest::SHA256.hexdigest(key + signature + principal.bytes + IcAgent::CBOR.encode(bytes))
abort 'Installation fixture changed' unless digest == 'f50bc9048e0413557a6f3791f6e863c7853cce8ed4724208d6672c9c5dd0b91b'
puts "fixture=#{digest}"
