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

  def inspect
    '#<ResumeUpdate>'
  end

  def call(id)
    row = @repository.fetch(id)
    return if row.fetch(:state) != :pending

    receipt = @actor.restore_update(:increment, record: row.fetch(:record), key: @key)
    begin
      result = receipt.wait(timeout: 5)
    rescue IcAgent::RejectError => e
      raise unless e.source == :certified && e.request_id == receipt.request_id

      return @repository.finish_if_pending(id, :rejected, e.reject_code)
    end
    @repository.finish_if_pending(id, :confirmed, result)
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
