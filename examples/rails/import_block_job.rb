# frozen_string_literal: true

require 'json'

# Create an import_cursors row per ledger and network. Store checkpoint as
# text. Keep the business write and cursor on the same database connection.
class ImportBlockJob < ActiveJob::Base
  def perform(cursor_id)
    row = ImportCursor.find(cursor_id)
    ledger = Rails.application.config.x.verified_ledger.call(row.network, row.ledger)
    previous = row.checkpoint
    ledger.sync_verified(previous && JSON.parse(previous), network: row.network) do |block, point|
      raise 'Wrong stream' unless point['network'] == row.network && point['ledger'] == row.ledger

      encoded = JSON.generate(point)
      row.class.transaction do
        matched = row.class.where(id: cursor_id, checkpoint: previous, network: row.network, ledger: row.ledger)
        return unless matched.update_all(checkpoint: encoded) == 1

        imported = Rails.application.config.x.import_block.call(block, point)
        raise 'Block import failed' if imported == false
      end
      previous = encoded
    end
  end
end
