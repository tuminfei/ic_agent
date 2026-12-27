# frozen_string_literal: true

require 'json'
require_relative '../spec/spec_helper'

# Loaded only by bin/verify-offline. A dry run never produces a suite audit.
RSpec.configure do |config|
  examples = []
  config.after(:example) { |example| examples << example }
  config.after(:suite) do
    Offline.verify!
    rows = examples.map { |example| [example.id, example.execution_result.status] }
    File.write(ENV.fetch('IC_AGENT_RESULT'), JSON.generate(
      seed: config.seed, offline: true, examples: rows
    ))
  end
end
