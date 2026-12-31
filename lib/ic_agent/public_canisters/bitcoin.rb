# frozen_string_literal: true

module IcAgent
  class PublicCanisters
    def bitcoin(network:)
      raise ArgumentError, 'Only Bitcoin mainnet is registered' unless network == :mainnet

      Bitcoin.new(@agent, rpc.fetch(:bitcoin), bridges.for_asset(assets.fetch('ckBTC')))
    end

    class Bitcoin
      include SafeInspection

      def initialize(agent, entry, bridge)
        @reader = Reader.new(agent, entry.fetch('canister'), File.read(File.join(__dir__, 'registry/bitcoin.did')))
        @bridge = bridge
      end

      def balance(address:, min_confirmations: 6)
        args = request(address, min_confirmations).merge('min_confirmations' => [min_confirmations])
        @reader.invoke(:bitcoin_get_balance_query, args).first
      end

      # Do not expose partial results from an inconsistent snapshot.
      def utxos(**options)
        collect_snapshot(**options).fetch(:outputs)
      end

      def snapshot(**options)
        Ractor.make_shareable(collect_snapshot(**options))
      end

      def collect_snapshot(address:, min_confirmations: 6, max_pages: 8, max_items: 10_000)
        raise ArgumentError unless address.is_a?(String)

        address = address.dup.freeze
        args = request(address, min_confirmations)
        unless max_pages.is_a?(Integer) && max_pages.between?(1, 64) && max_items.is_a?(Integer) && max_items.between?(1, 100_000)
          raise ArgumentError, 'Invalid Bitcoin budget'
        end
        filter = { 'min_confirmations' => min_confirmations }
        outputs = {}
        seen = {}
        tip = nil
        max_pages.times do
          page = @reader.invoke(:bitcoin_get_utxos_query, args.merge('filter' => [filter])).first
          current = [page.fetch('tip_height'), page.fetch('tip_block_hash')]
          tip ||= current
          raise ProtocolError, 'Inconsistent Bitcoin tip' unless current == tip && tip.last.size == 32

          page.fetch('utxos').each do |row|
            point = row.fetch('outpoint')
            raise ProtocolError, 'Invalid Bitcoin outpoint' if point.fetch('txid').size != 32 || outputs.key?(point)
            raise ProtocolError, 'Bitcoin item limit' if outputs.size >= max_items
            raise ProtocolError, 'Insufficient confirmations' if row.fetch('height') > tip.first + 1 - min_confirmations

            outputs[point] = row
          end
          cursor = page.fetch('next_page')
          if cursor.empty?
            return { address: address, network: :mainnet, confirmations: min_confirmations,
                     height: tip.first, hash: tip.last, outputs: outputs.values }
          end
          token = cursor.first
          unless cursor.size == 1 && token.size.between?(1, 4096) && !seen[token] && !page.fetch('utxos').empty?
            raise ProtocolError, 'Invalid Bitcoin pagination'
          end

          seen[token] = true
          filter = { 'page' => token }
        end
        raise ProtocolError, 'Bitcoin page limit'
      end

      private :collect_snapshot

      # A higher tip alone does not prove ancestry. These are observed
      # differences, never settlement or a guarantee against deeper reorgs.
      def self.changes(previous, current)
        %i[address network confirmations].each do |field|
          raise ArgumentError unless previous.fetch(field) == current.fetch(field)
        end
        raise ArgumentError unless previous.fetch(:network) == :mainnet
        before, after = [previous, current].map do |snapshot|
          rows = snapshot.fetch(:outputs)
          index = rows.to_h { |row| [row.fetch('outpoint'), row] }
          raise ProtocolError unless rows.size == index.size
          index
        end
        old = previous.fetch(:height)
        height = current.fetch(:height)
        fork = height < old || (height == old && previous.fetch(:hash) != current.fetch(:hash))
        { reorg_detected: fork, added: (after.keys - before.keys).map { |k| after.fetch(k) },
          removed: (before.keys - after.keys).map { |k| before.fetch(k) } }
      end

      private

      def request(address, confirmations)
        unless @bridge.valid_recipient?(address) && confirmations.is_a?(Integer) && confirmations.between?(0, 2**32 - 1)
          raise ArgumentError, 'Invalid Bitcoin mainnet request'
        end
        { 'network' => { 'mainnet' => nil }, 'address' => address }
      end
    end
  end
end
