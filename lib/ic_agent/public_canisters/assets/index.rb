# frozen_string_literal: true

module IcAgent
  class PublicCanisters
    class Asset
      def ledger
        type = symbol == 'TCYCLES' ? Standards::CyclesLedger : Standards::Ledger
        type.new(agent, details.fetch('ledger'))
      end

      def decimals
        Interface.new('ICRC-1').invoke(agent, details.fetch('ledger'), 'icrc1_decimals', read_only: true)
      end

      def supported_standards
        Interface.new('ICRC-1').invoke(agent, details.fetch('ledger'), 'icrc1_supported_standards', read_only: true)
      end

      def index
        Index.new(agent, details)
      end
    end

    class Index
      include SafeInspection

      Page = Data.define(:transactions, :balance, :next_cursor, :oldest_tx_id)

      def initialize(agent, details)
        @ledger = details.fetch('ledger')
        @icp = details.fetch('symbol') == 'ICP'
        file = @icp ? 'icp_index.did' : 'index.did'
        @reader = Reader.new(agent, details.fetch('index'), File.read(File.join(__dir__, '../registry', file)))
      end

      def synced_blocks
        verify_ledger
        @reader.invoke(:status).first.fetch('num_blocks_synced')
      end

      def subaccounts(owner, start: nil)
        raise ProtocolError, 'ICP Index does not list subaccounts' if @icp

        verify_ledger
        @reader.invoke(:list_subaccounts, Standards::Account.new(owner, subaccount: start).to_h
          .transform_keys { |key| key == 'subaccount' ? 'start' : key }).first
      end

      # The cursor is exclusive. Index history can lag and is not a ledger proof.
      def transactions(account, limit: 20, start: nil)
        raise ArgumentError, 'Expected Account' unless account.is_a?(Standards::Account)
        raise ArgumentError, 'Invalid page size' unless limit.is_a?(Integer) && limit.between?(1, 1000)
        raise ArgumentError, 'Invalid cursor' unless start.nil? || (start.is_a?(Integer) && start >= 0)

        verify_ledger
        args = { 'account' => account.to_h, 'start' => start.nil? ? [] : [start], 'max_results' => limit }
        result = @reader.invoke(:get_account_transactions, args).first
        data = result.fetch('Ok') { raise ProtocolError, 'Index rejected history request' }
        rows = data.fetch('transactions')
        raise ProtocolError, 'Oversized index page' if rows.size > limit

        cursor = start
        rows.each do |row|
          id = row.fetch('id')
          raise ProtocolError, 'Invalid transaction order' unless id.is_a?(Integer) && id >= 0 && (!cursor || id < cursor)

          cursor = id
        end
        oldest = data.fetch('oldest_tx_id').first
        if oldest && (rows.empty? ? start.nil? || start > oldest : cursor < oldest)
          raise ProtocolError, 'Inconsistent index history'
        end
        more = !rows.empty? && cursor.positive? && (!oldest || cursor > oldest)
        Page.new(rows, data.fetch('balance'), more ? cursor : nil, oldest)
      end

      def each_transaction(account, limit: 20, max_pages: 10)
        return enum_for(__method__, account, limit: limit, max_pages: max_pages) unless block_given?
        raise ArgumentError, 'Invalid page budget' unless max_pages.is_a?(Integer) && max_pages.positive?

        cursor = nil
        max_pages.times do
          page = transactions(account, limit: limit, start: cursor)
          page.transactions.each { |row| yield row }
          cursor = page.next_cursor
          return unless cursor
        end
        raise ProtocolError, 'Index page limit reached'
      end

      private

      def verify_ledger
        raise VerificationError, 'Index ledger mismatch' unless @reader.invoke(:ledger_id) == [@ledger]
      end
    end
  end
end
