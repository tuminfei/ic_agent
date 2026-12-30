# frozen_string_literal: true

require_relative '../rails/resume_update_job'

class ExampleRepository
  def initialize(record)
    @row = { state: :pending, record: record }
  end

  def fetch(id)
    raise unless id == 7

    @row
  end

  # Use an atomic UPDATE WHERE state = 'pending' in the real repository.
  def finish_if_pending(id, state, result)
    fetch(id).merge!(state: state, result: result) if fetch(id)[:state] == :pending
  end
end

client = IcAgent::Client.new("http://127.0.0.1:1")
submissions = 0
client.define_singleton_method(:submit) do |*|
  submissions += 1
  IcAgent::HttpTransport::Response.new(202, {}, ''.b)
end
agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
actor = IcAgent::Actor.new(agent, 'ryjl3-tyaaa-aaaaa-aaaba-cai', 'service : { increment : () -> (nat) }')
key = SecureRandom.random_bytes(32)
record = actor.submit_update(:increment).recovery_record(key: key)
repo = ExampleRepository.new(record)
# Simulate status replies, keeping the SDK's record validation.
reads = 0
restore = actor.method(:restore_update)
actor.define_singleton_method(:restore_update) do |*args, **options|
  receipt = restore.call(*args, **options)
  receipt.define_singleton_method(:wait) do |timeout:|
    reads += 1
    raise IcAgent::UnknownOutcomeError if reads == 1

    [1]
  end
  receipt
end
3.times do
  worker = ResumeUpdate.new(repository: repo, actor: actor, key: key)
  raise 'Worker exposes recovery state' unless worker.inspect == '#<ResumeUpdate>'

  worker.call(7)
rescue IcAgent::UnknownOutcomeError
  next
end
raise unless repo.fetch(7)[:state] == :confirmed && reads == 2 && submissions == 1

puts 'PASS status-only worker retry and terminal replay'
