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

# Only a certified rejection of the pending request can finalize the row.
id = 'a'.b * 32
[[:query, id], [:certified, 'b'.b * 32], [:certified, id]].each do |source, rejected_id|
  receipt = Struct.new(:request_id).new(id)
  receipt.define_singleton_method(:wait) do |timeout:|
    raise unless timeout == 5

    raise IcAgent::RejectError.new(request_id: rejected_id, source: source, reject_code: 4)
  end
  actor = Object.new
  actor.define_singleton_method(:restore_update) { |*, **| receipt }
  repo = Object.new
  repo.define_singleton_method(:fetch) { |_| { state: :pending, record: 'fixture' } }
  writes = []
  repo.define_singleton_method(:finish_if_pending) { |*args| writes << args }
  terminal = source == :certified && rejected_id == id
  begin
    ResumeUpdate.new(repository: repo, actor: actor, key: 'k' * 32).call(7)
    raise unless terminal && writes == [[7, :rejected, 4]]
  rescue IcAgent::RejectError
    raise if terminal || !writes.empty?
  end
end
puts 'PASS certified rejection binding'
