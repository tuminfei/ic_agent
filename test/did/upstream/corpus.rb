# frozen_string_literal: true

require 'json'
require 'digest'
require 'fileutils'

module Corpus
  FILES = JSON.parse(File.read(File.join(__dir__, 'manifest.json'))).freeze
  ROOT = File.expand_path(ARGV.fetch(0))
  CASES = FILES.reject { |_, entry| entry.fetch('kind') == 'dependency' }.freeze

  def self.source(entry)
    File.join(ROOT, entry.fetch('repo'), entry.fetch('path'))
  end

  def self.verify(bytes, expected, name)
    raise "Digest mismatch for #{name}" unless Digest::SHA256.hexdigest(bytes) == expected
    bytes
  end

  def self.read(path, digest)
    verify(File.binread(path), digest, path).force_encoding('UTF-8')
  end

  def self.verify_sources!
    raise 'Unexpected corpus size' unless FILES.size == 56 && CASES.size == 52

    FILES.each_value { |entry| read(source(entry), entry.fetch('sha256')) }
  end
end
