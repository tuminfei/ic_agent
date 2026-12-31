# frozen_string_literal: true

require_relative 'lib/ic_agent/version'

Gem::Specification.new do |spec|
  spec.name = 'ic_agent'
  spec.version = IcAgent::VERSION
  spec.authors = ['Terry.Tu']
  spec.email = ['tuminfei1981@gmail.com']

  spec.summary = 'Ruby SDK for the Internet Computer (ICP)'
  spec.description = 'Call Internet Computer (ICP) canisters from Ruby. Encode and decode Candid values, ' \
                     'build actors from DID files, sign queries and updates, and verify certified responses.'
  spec.homepage = 'https://github.com/tuminfei/ic_agent'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 3.4.0'

  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = spec.homepage
  spec.metadata['changelog_uri'] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata['documentation_uri'] = 'https://tuminfei.github.io/ic_agent/'

  spec.files = Dir.chdir(__dir__) do
    Dir['exe/ic-agent', 'lib/**/*.rb', 'lib/ic_agent/assets/*.did', 'lib/ic_agent/public_canisters/registry/*.did', 'lib/ic_agent/interfaces/*.json', 'docs/protocol/public-canisters-1.9.json', 'sig/**/*.rbs', 'README.md', 'LICENSE.txt'].sort
  end
  spec.bindir = 'exe'
  spec.executables = ['ic-agent']
  spec.require_paths = ['lib']

  spec.add_dependency 'base64', '~> 0.2'
  spec.add_dependency 'logger', '~> 1.6'
  spec.add_dependency 'base32', '~> 0.3.4'
  spec.add_dependency 'bls12-381', '~> 0.5.0'
  spec.add_dependency 'ecdsa', '~> 1.2'
  spec.add_dependency 'ed25519', '~> 1.3'
  spec.add_dependency 'faraday', '~> 2.7', '>= 2.7.4'
  spec.add_dependency 'leb128', '~> 1.0'
  spec.add_dependency 'rbsecp256k1', '~> 6.0'
  spec.add_dependency 'ruby-enum', '~> 1.2'
end
