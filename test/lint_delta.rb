# frozen_string_literal: true

require 'json'
require 'open3'

def offenses(directory)
  Dir.chdir(directory) do
    files = Dir['{lib,spec,test}/**/*.rb', 'Rakefile', 'Gemfile', '*.gemspec', 'bin/*'].select do |path|
      File.file?(path) && (!path.start_with?('bin/') || File.open(path, &:readline).include?('ruby'))
    end
    output, status = Open3.capture2('rubocop', '--only', 'Lint', '--format', 'json',
                                   '--no-parallel', *files)
    abort 'RuboCop failed' unless [0, 1].include?(status.exitstatus)

    JSON.parse(output).fetch('files').flat_map do |file|
      path = file.fetch('path')
      lines = File.readlines(path)
      file.fetch('offenses').map do |item|
        line = item.fetch('location').fetch('start_line')
        [path, item.fetch('cop_name'), lines.fetch(line - 1).strip]
      end
    end.tally
  end
end

baseline = offenses(ARGV.fetch(0))
current = offenses('.')
added = current.sum do |key, count|
  delta = [count - baseline.fetch(key, 0), 0].max
  warn "#{key[0]} #{key[1]} +#{delta}" if delta.positive?
  delta
end
puts "RuboCop Lint: baseline=#{baseline.values.sum} current=#{current.values.sum} added=#{added}"
abort 'New Lint offenses' unless added.zero?
