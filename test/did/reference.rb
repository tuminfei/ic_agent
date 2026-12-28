# frozen_string_literal: true

require 'json'
require 'tempfile'
require 'open3'

abort 'Missing didc' unless system('didc', '--version')
JSON.parse(File.read(File.join(__dir__, 'cases.json'))).each do |name, source|
  Tempfile.create(['case', '.did']) do |file|
    file.write(source)
    file.flush
    _, error, status = Open3.capture3('didc', 'check', file.path)
    abort "#{name} unexpected result: #{error}" unless status.success? != name.start_with?('reject_')
    puts "#{name} #{status.success? ? 'accepted' : 'rejected'}"
  end
end
