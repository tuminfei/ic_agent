target :consumer do
  signature 'sig'
  signature 'test/types/examples.rbs'
  library 'tempfile'
  library 'digest'
  library 'open3'
  library 'securerandom'
  check 'examples'
  check 'test/types/invalid.rb' if ENV['IC_NEGATIVE_TYPES']
end
