# frozen_string_literal: true

require 'json'
require_relative '../spec/spec_helper'

# Loaded only by bin/verify-offline. A dry run never produces a suite audit.
RSpec.configure do |config|
  examples = []
  config.after(:example) { |example| examples << example }
  config.after(:suite) do
    Offline.verify!
    examples.each do |example|
      error = example.execution_result.exception
      next unless error

      location = error.backtrace_locations&.first
      File.open(ENV.fetch('IC_AGENT_DIAGNOSTIC'), 'a') do |file|
        file.puts "#{example.id} #{error.class} #{location&.path}:#{location&.lineno}"
      end
    end
    rows = examples.map { |example| [example.id, example.execution_result.status] }
    File.write(ENV.fetch('IC_AGENT_RESULT'), JSON.generate(
      seed: config.seed, offline: true, examples: rows
    ))
  end
end
