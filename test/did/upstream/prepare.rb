# frozen_string_literal: true

# Separate the networked source download from offline reference compilation.
require 'open3'
require_relative 'corpus'

def capture(*cmd)
  bytes, _, status = Open3.capture3(*cmd, binmode: true)
  raise "Failed: #{cmd.first} #{cmd.last}" unless status.success?
  bytes
end

def reference(name, entry, binary)
  path = Corpus.source(entry)
  graph = capture(binary, path)
  _, _, status = Open3.capture3('didc', 'check', path)
  if entry.fetch('kind') == 'reject'
    raise "Unexpected acceptance: #{name}" unless status.exitstatus == 1 && JSON.parse(graph).nil?
    return
  end
  raise "didc rejected #{name}" unless status.success?

  File.binwrite(File.join(Corpus::ROOT, "#{name}.json"), Corpus.verify(graph, entry.fetch('graph'), name))
  return unless entry.key?('flat')

  flat = capture('didc', 'bind', '-t', 'did', path)
  File.binwrite(File.join(Corpus::ROOT, "#{name}.did"), Corpus.verify(flat, entry.fetch('flat'), name))
end

case ARGV.fetch(1)
when 'fetch'
  Corpus::FILES.each do |name, entry|
    path = Corpus.source(entry)
    next if File.file?(path)

    url = "https://raw.githubusercontent.com/#{entry.fetch('repo')}/#{entry.fetch('rev')}/#{entry.fetch('path')}"
    bytes = capture('curl', '-fsS', '--max-time', '45', '--retry', '2', url)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, Corpus.verify(bytes, entry.fetch('sha256'), name))
  end
  Corpus.verify_sources!
  puts "Verified #{Corpus::FILES.size} sources"
when 'reference'
  Corpus.verify_sources!
  abort 'Expected didc 0.5.3' unless capture('didc', '--version').strip == 'didc 0.5.3'
  Corpus::CASES.each { |name, entry| reference(name, entry, ARGV.fetch(2)) }
  puts "Verified #{Corpus::CASES.size} Rust outcomes"
else
  abort 'Usage: ruby prepare.rb DIRECTORY fetch|reference [REFERENCE_BINARY]'
end
