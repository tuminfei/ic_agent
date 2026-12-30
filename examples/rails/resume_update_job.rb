# frozen_string_literal: true

require 'ic_agent'

# Provide the repository, original actor and secret through the application.
# The queue gets an opaque primary key. Only status reads may be retried.
class ResumeUpdate
  def initialize(repository:, actor:, key:)
    @repository = repository
    @actor = actor
    @key = key
  end

  def call(id)
    row = @repository.fetch(id)
    return if row.fetch(:state) != :pending

    receipt = @actor.restore_update(:increment, record: row.fetch(:record), key: @key)
    result = receipt.wait(timeout: 5)
    @repository.finish_if_pending(id, :confirmed, result)
  rescue IcAgent::RejectError => e
    @repository.finish_if_pending(id, :rejected, e.reject_code)
  end
end

if defined?(ActiveJob::Base)
  class ResumeUpdateJob < ActiveJob::Base
    retry_on IcAgent::UnknownOutcomeError, wait: 10, attempts: 6

    def perform(id)
      Rails.application.config.x.ic_recovery.call(id)
    end
  end
end
