# frozen_string_literal: true

require_relative '../../../spec/support/offline'
require 'ic_agent'
require_relative 'corpus'
require_relative 'signature_check'

def reject(source, message)
  IcAgent::Actor.new(Object.new, 'offline', source)
  raise 'Unexpected Actor acceptance'
rescue IcAgent::ValueError => e
  raise unless message.match?(e.message)
end

def replay(name, entry)
  source = Corpus.read(Corpus.source(entry), entry.fetch('sha256'))
  case entry.fetch('kind')
  when 'reject'
    reject(source, /DID (lexical|syntax|semantic) error/)
    return 0
  when 'import'
    reject(source, /imports are unsupported/)
    source = Corpus.read(File.join(Corpus::ROOT, "#{name}.did"), entry.fetch('flat'))
  end
  graph = JSON.parse(Corpus.read(File.join(Corpus::ROOT, "#{name}.json"), entry.fetch('graph')))
  parser = IcAgent::Ast::Parser.new
  parser.parse(source)
  raise 'Declaration count mismatch' unless parser.ic_types.size == graph.fetch('types')
  if entry.fetch('kind') == 'types'
    raise 'Unexpected service' if parser.ic_service || graph.fetch('methods')
    reject(source, /Missing DID service/)
    return 0
  end

  actor = IcAgent::Actor.new(Object.new, 'offline', source)
  raise 'Wrong source' unless actor.did_source == :explicit && actor.did_sha256 == Digest::SHA256.hexdigest(source)
  DidSignatureCheck.new(graph).check(actor.instance_variable_get(:@service))
end

Corpus.verify_sources!
failures = []
methods = 0
Corpus::CASES.each do |name, entry|
  count = replay(name, entry)
  methods += count
  puts "PASS #{name} #{entry.fetch('kind')} methods=#{count}"
rescue StandardError, SystemStackError => e
  failures << name
  warn "FAIL #{name} #{e.class} #{e.message[0, 180]}"
end
Offline.verify!
puts "cases=#{Corpus::CASES.size} failed=#{failures.size} methods=#{methods} network_attempts=0"
abort "Failed: #{failures.join(', ')}" unless failures.empty?
