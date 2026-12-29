target :consumer do
  signature 'sig'
  signature 'test/types/examples.rbs'
  library 'tempfile'
  library 'digest'
  check 'examples'
  check 'test/types/invalid.rb' if ENV['IC_NEGATIVE_TYPES']
end
