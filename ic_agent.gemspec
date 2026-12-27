# frozen_string_literal: true

require_relative 'lib/ic_agent/version'

Gem::Specification.new do |spec|
  spec.name = 'ic_agent'
  spec.version = IcAgent::VERSION
  spec.authors = ['Terry.Tu']
  spec.email = ['tuminfei1981@gmail.com']

  spec.summary = 'ICP Agent'
  spec.description = 'ICP Agent.'
  spec.homepage = 'https://github.com/tuminfei/ic_agent'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 2.6.0'

  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = spec.homepage
  spec.metadata['changelog_uri'] = spec.homepage
  spec.metadata['documentation_uri'] = 'https://tuminfei.github.io/ic_agent.github.com/'

  spec.files = Dir.chdir(__dir__) do
    Dir['lib/**/*.rb', 'lib/**/*.treetop', 'sig/**/*.rbs', 'README.md', 'LICENSE.txt'].sort
  end
  spec.require_paths = ['lib']

  spec.add_dependency 'base64', '~> 0.2'
  spec.add_dependency 'logger', '~> 1.6'
  spec.add_dependency 'base32', '~> 0.3.4'
  spec.add_dependency 'bitcoin-ruby', '~> 0.0.20'
  spec.add_dependency 'bls12-381', '~> 0.3.0'
  spec.add_dependency 'cbor', '~> 0.5.9.6'
  spec.add_dependency 'ctf-party', '~> 2.3'
  spec.add_dependency 'ecdsa', '~> 1.2'
  spec.add_dependency 'ed25519', '~> 1.3'
  spec.add_dependency 'faraday', '~> 2.7', '>= 2.7.4'
  spec.add_dependency 'leb128', '~> 1.0'
  spec.add_dependency 'rbsecp256k1', '~> 6.0'
  spec.add_dependency 'ruby-enum', '~> 0.9.0'
  spec.add_dependency 'rubytree', '~> 2.0'
  spec.add_dependency 'treetop', '~> 1.6', '>= 1.6.12'
end
