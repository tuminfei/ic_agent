# frozen_string_literal: true

require 'open3'
require 'rbconfig'

root = File.expand_path('../examples', __dir__)
files = [File.join(root, 'offline.rb')] + Dir[File.join(root, 'offline/*.rb')].sort
abort 'Unexpected offline example count' unless files.size == 107
files.each do |file|
  output, status = Open3.capture2(RbConfig.ruby, file)
  abort "Failed example #{File.basename(file)}" unless status.success? && output.start_with?('PASS ', 'owner=')

  puts output
end
