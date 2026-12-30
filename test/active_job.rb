# frozen_string_literal: true

# Optional consumer check. Run with activejob installed outside the SDK bundle.
require 'active_job'
require_relative '../examples/rails/resume_update_job'

class TestResumeJob < ResumeUpdateJob
  def perform(id)
    raise 'Unexpected job argument' unless id == 7

    super
  end
end

# Only application configuration is simulated. Exercise Active Job serialization
# and retry_on with its in-memory test queue.
module Rails
  def self.application
    self
  end

  def self.config
    self
  end

  def self.x
    self
  end

  def self.ic_recovery
    @worker ||= lambda do |id|
      raise IcAgent::UnknownOutcomeError if (@count = (@count || 0) + 1) == 1

      @done = id
    end
  end

  def self.done
    @done
  end
end
ActiveJob::Base.queue_adapter = :test
TestResumeJob.perform_now(7)
queue = TestResumeJob.queue_adapter.enqueued_jobs
abort 'Expected one status retry' unless queue.size == 1
ActiveJob::Base.execute(queue.shift)
abort 'Expected successful retry' unless Rails.done == 7 && queue.empty?
puts 'PASS Active Job retry'
