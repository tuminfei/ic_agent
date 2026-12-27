# frozen_string_literal: true

require_relative 'support/offline'

RSpec.configure do |config|
  config.fail_if_no_examples = true
  config.after(:suite) { Offline.verify! }
end

require 'ic_agent'
