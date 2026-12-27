# frozen_string_literal: true

require_relative 'support/offline'

RSpec.configure do |config|
  config.after(:suite) { Offline.verify! }
end

require 'ic_agent'
