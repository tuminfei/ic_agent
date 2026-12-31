# frozen_string_literal: true

# Optional integration. Rails and SQLite are external consumer dependencies.
require 'tmpdir'
require 'rbconfig'
if ARGV.empty?
  %w[confirmed rejected].each do |outcome|
    Dir.mktmpdir do |dir|
      %w[submit recover].each do |phase|
        system(RbConfig.ruby, '-I', File.expand_path('../lib', __dir__), File.expand_path(__FILE__), dir, phase, outcome, exception: true)
      end
    end
  end
  puts 'PASS Rails restart, SQLite and competing Active Job workers'
  exit
end
require 'rails'
require 'active_record/railtie'
require 'active_job/railtie'
require_relative '../examples/rails/resume_update_job'

dir, phase, outcome = ARGV
ENV['DATABASE_URL'] = "sqlite3:#{dir}/receipts.db"
class LocalApp < Rails::Application
  config.root = ARGV.first
  config.eager_load = false
  config.secret_key_base = SecureRandom.hex(64)
  config.logger = Logger.new(File::NULL)
  config.active_job.queue_adapter = :test
end
LocalApp.initialize!
require_relative '../examples/rails/import_block_job'
class ImportCursor < ActiveRecord::Base
end

if phase == 'submit'
  ActiveRecord::Base.connection.create_table(:import_cursors) do |table|
    table.string :network, :ledger
    table.text :checkpoint
    table.integer :imports, default: 0
  end
  ImportCursor.create!(network: 'local', ledger: 'ledger')
end
reader = Object.new
reader.define_singleton_method(:sync_verified) do |point, network:, &consume|
  start = point ? point.fetch('index') + 1 : 0
  (start..1).each { |i| consume.call({}, { 'network' => network, 'ledger' => 'ledger', 'index' => i }) }
end
Rails.application.config.x.verified_ledger = ->(*) { reader }
Rails.application.config.x.import_block = lambda do |_, point|
  ImportCursor.where(id: 1).update_all('imports = imports + 1')
  if phase == 'submit' && point['index'] == 1
    raise IOError if outcome == 'confirmed'
    false
  end
end
if phase == 'submit'
  begin
    ImportBlockJob.perform_now(1)
    abort 'Expected rollback'
  rescue IOError, RuntimeError => error
    raise unless outcome == 'confirmed' ? error.is_a?(IOError) : error.message == 'Block import failed'
    row = ImportCursor.find(1)
    abort unless row.imports == 1 && JSON.parse(row.checkpoint)['index'] == 0
  end
else
  2.times.map { Thread.new { ActiveRecord::Base.connection_pool.with_connection { ImportBlockJob.perform_now(1) } } }.each(&:value)
  abort unless ImportCursor.find(1).imports == 2
end


class ReceiptRow < ActiveRecord::Base
  def self.fetch(id)
    row = find(id)
    { state: row.state.to_sym, record: row.payload }
  end

  def self.finish_if_pending(id, state, result)
    answer = state == :rejected ? result : result.first
    where(id: id, state: 'pending').update_all(state: state.to_s, answer: answer, payload: nil)
  end
end
client = IcAgent::Client.new('http://127.0.0.1:1')
client.define_singleton_method(:submit) do |*|
  File.open(File.join(dir, 'count'), 'a') { |f| f.puts 'sent' }
  raise IcAgent::TransportError, 'Simulated lost response'
end
agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
actor = IcAgent::Actor.new(agent, 'ryjl3-tyaaa-aaaaa-aaaba-cai', 'service : { increment: () -> (nat) }')
key_path = File.join(dir, 'disposable')
begin
  if phase == 'submit'
    ActiveRecord::Base.connection.create_table(:receipt_rows) do |table|
      table.string :state
      table.binary :payload
      table.integer :answer
    end
    key = SecureRandom.random_bytes(32)
    File.binwrite(key_path, key)
    begin
      actor.submit_update(:increment)
      abort 'Expected response loss'
    rescue IcAgent::UnknownOutcomeError => error
      record = error.recovery_record(key: key)
    end
    ReceiptRow.create!(state: 'pending', payload: record)
  else
    mismatched = true
    restore = actor.method(:restore_update)
    actor.define_singleton_method(:restore_update) do |*args, **kwargs|
      receipt = restore.call(*args, **kwargs)
      receipt.define_singleton_method(:wait) do |timeout:|
        raise unless timeout.positive?
        if mismatched || outcome == 'rejected'
          id = mismatched ? 'wrong' : request_id
          raise IcAgent::RejectError.new(request_id: id, source: :certified, reject_code: 4)
        end
        [1]
      end
      receipt
    end
    Rails.application.config.x.ic_recovery = ResumeUpdate.new(repository: ReceiptRow, actor: actor, key: File.binread(key_path))
    begin
      ResumeUpdateJob.perform_now(1)
      abort 'Accepted unrelated rejection'
    rescue IcAgent::RejectError
      abort unless ReceiptRow.fetch(1)[:state] == :pending
    end
    mismatched = false
    2.times.map { Thread.new { ActiveRecord::Base.connection_pool.with_connection { ResumeUpdateJob.perform_now(1) } } }.each(&:value)
    abort unless ReceiptRow.find(1).attributes.values_at('state', 'answer', 'payload') == [outcome, outcome == 'confirmed' ? 1 : 4, nil]
    abort unless File.readlines(File.join(dir, 'count')).size == 1
  end
ensure
  ActiveRecord::Base.connection_pool.disconnect!
end
