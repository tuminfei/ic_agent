# frozen_string_literal: true

require_relative 'interfaces'

module IcAgent
  module Standards
    # ICRC-10 self-description only. Never dereference returned URLs.
    def self.discover(agent, canister_id)
      id = Principal.from_str(canister_id).to_str
      rows = Interface.new('ledger').invoke(agent, id, 'icrc10_supported_standards', read_only: true)
      raise ProtocolError unless rows.is_a?(Array) && rows.length <= 256

      rows.map do |row|
        raise ProtocolError unless row.is_a?(Hash)
        name, url = row.values_at('name', 'url')
        raise ProtocolError unless name.is_a?(String) && name.bytesize.between?(1, 128) &&
                                   url.is_a?(String) && url.bytesize.between?(1, 2048)

        { 'name' => name.dup.freeze, 'url' => url.dup.freeze }.freeze
      end.freeze
    end

    class Account
      attr_reader :owner, :subaccount

      def initialize(owner, subaccount: nil)
        @owner = (owner.is_a?(Principal) ? owner : Principal.from_str(owner)).to_str.freeze
        @subaccount = self.class.bytes(subaccount)
        freeze
      end

      def self.bytes(value)
        return nil if value.nil?

        raise ArgumentError, 'Expected 32 subaccount bytes' unless value.is_a?(String) && value.bytesize == 32

        value.b.freeze
      end

      def to_h
        { 'owner' => owner, 'subaccount' => subaccount ? [subaccount.bytes] : [] }
      end
    end

    class Service
      def initialize(agent, canister_id)
        @agent = agent
        @id = Principal.from_str(canister_id).to_str.freeze
      end

      private

      def invoke(interface, name, *args, route: @id, read_only: false)
        Interface.new(interface).invoke(@agent, @id, name, *args, route: route, read_only: read_only)
      end

      def nat(value)
        raise ArgumentError, 'Expected a nonnegative integer' unless value.is_a?(Integer) && value >= 0

        value
      end

      def opt(value)
        value.nil? ? [] : [value]
      end

      def account(value)
        raise ArgumentError, 'Expected Account' unless value.is_a?(Account)

        value.to_h
      end

      def fields(subaccount, memo, created_at_time, source = 'from_subaccount')
        raise ArgumentError, 'Expected memo bytes' unless memo.nil? || memo.is_a?(String)

        { source => opt(Account.bytes(subaccount)&.bytes), 'memo' => opt(memo&.bytes),
          'created_at_time' => opt(created_at_time.nil? ? nil : nat(created_at_time)) }
      end
    end

    class Ledger < Service
      def balance_of(owner)
        invoke('ICRC-1', 'icrc1_balance_of', account(owner))
      end

      def metadata
        invoke('ICRC-1', 'icrc1_metadata')
      end

      def fee
        invoke('ICRC-1', 'icrc1_fee')
      end

      def transfer(to:, amount:, fee: nil, from_subaccount: nil, memo: nil, created_at_time: nil)
        args = fields(from_subaccount, memo, created_at_time)
        args.merge!('to' => account(to), 'amount' => nat(amount), 'fee' => optional_nat(fee))
        invoke('ICRC-1', 'icrc1_transfer', args)
      end

      def approve(spender:, amount:, expected_allowance: nil, expires_at: nil, fee: nil,
                  from_subaccount: nil, memo: nil, created_at_time: nil)
        args = fields(from_subaccount, memo, created_at_time)
        args.merge!('spender' => account(spender), 'amount' => nat(amount), 'fee' => optional_nat(fee),
                    'expected_allowance' => optional_nat(expected_allowance), 'expires_at' => optional_nat(expires_at))
        invoke('ICRC-2', 'icrc2_approve', args)
      end

      def allowance(owner:, spender:)
        invoke('ICRC-2', 'icrc2_allowance', { 'account' => account(owner), 'spender' => account(spender) })
      end

      def transfer_from(from:, to:, amount:, fee: nil, spender_subaccount: nil, memo: nil, created_at_time: nil)
        args = fields(spender_subaccount, memo, created_at_time, 'spender_subaccount')
        args.merge!('from' => account(from), 'to' => account(to), 'amount' => nat(amount), 'fee' => optional_nat(fee))
        invoke('ICRC-2', 'icrc2_transfer_from', args)
      end

      private

      def optional_nat(value)
        opt(value.nil? ? nil : nat(value))
      end
    end

    class CyclesLedger < Ledger
      def withdraw(to:, amount:, from_subaccount: nil, created_at_time: nil)
        args = fields(from_subaccount, nil, created_at_time).except('memo')
        args.merge!('to' => Principal.from_str(to).to_str, 'amount' => nat(amount))
        invoke('cycles-ledger', 'withdraw', args)
      end
    end

    class Management < Service
      CANISTER_METHODS = %w[start_canister stop_canister canister_status delete_canister
                            canister_info update_settings install_code uninstall_code].freeze

      def initialize(agent)
        super(agent, 'aaaaa-aa')
      end

      def canister_metrics(id)
        call('canister_metrics', { 'canister_id' => id })
      end

      # IC ranges have an exclusive upper bound. An unfiltered read returns the newest logs.
      def fetch_canister_logs(id, by_idx: nil, by_timestamp_nanos: nil)
        raise ArgumentError, 'Choose one log filter' unless by_idx.nil? || by_timestamp_nanos.nil?

        range = by_idx.nil? ? by_timestamp_nanos : by_idx
        filter = []
        unless range.nil?
          check_range(range)
          name = by_idx.nil? ? 'by_timestamp_nanos' : 'by_idx'
          filter << { name => { 'start' => range.begin, 'end' => range.end } }
        end
        call('fetch_canister_logs', { 'canister_id' => id, 'filter' => filter }).fetch('canister_log_records')
      end

      def each_canister_log(id, by_idx:, max_requests: 32)
        check_range(by_idx)
        raise ArgumentError, 'Invalid request limit' unless max_requests.is_a?(Integer) && max_requests.positive?
        return enum_for(__method__, id, by_idx: by_idx, max_requests: max_requests) unless block_given?

        cursor = by_idx.begin
        max_requests.times do
          rows = fetch_canister_logs(id, by_idx: cursor...by_idx.end)
          return if rows.empty?

          previous = cursor
          indices = rows.map { |row| row['idx'] if row.is_a?(Hash) }
          unless indices.all? { |i| i.is_a?(Integer) && by_idx.cover?(i) } && indices.each_cons(2).all? { |a, b| a < b }
            raise ProtocolError, 'Invalid log index order'
          end
          rows.zip(indices).each do |row, index|
            next if index < cursor

            yield row
            cursor = index + 1
          end
          return if cursor == by_idx.end
          raise ProtocolError, 'No log progress' if cursor == previous
        end
        raise ProtocolError, 'Log request limit reached'
      end

      def call(method, arguments = {}, subnet: nil)
        name = method.to_s
        if name == 'list_canisters'
          raise ArgumentError, 'Missing subnet or unexpected arguments' unless subnet && arguments.empty?

          return invoke('ic', name, route: Subnet.new(subnet))
        end
        if %w[create_canister provisional_create_canister_with_cycles].include?(name)
          raise ArgumentError, 'Missing subnet' unless subnet

          return invoke('ic', name, arguments, route: Subnet.new(subnet))
        end
        if %w[canister_metrics fetch_canister_logs].include?(name) && !subnet
          target = Principal.from_str(arguments.fetch('canister_id')).to_str
          arguments = { 'filter' => [] }.merge(arguments) if name == 'fetch_canister_logs'
          return invoke('ic', name, arguments, route: target, read_only: true)
        end
        raise ProtocolError, 'Unsupported management route' unless CANISTER_METHODS.include?(name) && !subnet

        target = Principal.from_str(arguments.fetch('canister_id')).to_str
        invoke('ic', name, arguments, route: target)
      end

      private

      def check_range(range)
        return if range.is_a?(Range) && range.exclude_end? && range.begin.is_a?(Integer) &&
                  range.end.is_a?(Integer) && range.begin >= 0 && range.begin < range.end && range.end < 2**64

        raise ArgumentError, 'Expected a nonempty start...end range of nat64 values'
      end
    end

    class Governance < Service
      QUERIES = %w[get_neuron_ids get_neuron_info get_proposal_info list_proposals get_pending_proposals].freeze

      def query(name, *args)
        raise ProtocolError, 'Unsupported governance query' unless QUERIES.include?(name.to_s)

        invoke('governance', name, *args, read_only: true)
      end
    end
  end
end

module IcAgent
  module Standards
    class Blocks < Service
      # Follow archive callbacks as queries only. A missing or repeated page
      # terminates with an explicit error instead of a partial history.
      def each_block(start:, length:, page_size: 100, max_requests: 1000)
        return enum_for(__method__, start: start, length: length, page_size: page_size,
                        max_requests: max_requests) unless block_given?

        cursor = nat(start)
        limit = cursor + nat(length)
        raise ArgumentError, 'Invalid page size' unless nat(page_size).between?(1, 10_000)

        pinned = false
        budget = nat(max_requests)
        while cursor < limit
          finish = [limit, cursor + page_size].min
          work = [[@id, 'icrc3_get_blocks', cursor, finish - cursor]]
          blocks = {}
          seen = {}
          until work.empty?
            entry = work.shift
            raise ProtocolError, 'Repeated archive callback' if seen[entry]
            raise ProtocolError, 'Archive request limit' if budget.zero?

            seen[entry] = true
            budget -= 1
            id, method, first, count = entry
            ranges = [{ 'start' => first, 'length' => count }]
            # Archive methods follow the ICRC-3 callback signature even when
            # their exported name differs from the ledger method.
            schema = Interface.new('ICRC-3')
            _, args, returns = schema.signature('icrc3_get_blocks')
            input = Candid.encode([{ type: args.first, value: ranges }])
            page = @agent.query_raw(id, method, input, returns, id).first.fetch('value')
            if id == @id && method == 'icrc3_get_blocks'
              log_length = nat(page.fetch('log_length'))
              if pinned && log_length < limit
                raise ProtocolError, "Ledger length regressed at block #{cursor}"
              end

              limit = [limit, log_length].min
              pinned = true
              finish = [finish, limit].min
            end
            page.fetch('blocks').each do |item|
              index = nat(item.fetch('id'))
              unless index >= first && index < first + count && index < finish && !blocks.key?(index)
                raise ProtocolError, 'Unexpected or duplicate block'
              end

              blocks[index] = item.fetch('block')
            end
            page.fetch('archived_blocks').each do |archive|
              target, callback = archive.fetch('callback')
              raise ProtocolError, 'Invalid archive target' if target == 'aaaaa-aa' || !callback.is_a?(String) || callback.empty?

              target = Principal.from_str(target).to_str
              archive.fetch('args').each do |range|
                offset, size = nat(range.fetch('start')), nat(range.fetch('length'))
                unless offset >= first && size.positive? && offset + size <= [finish, first + count].min
                  raise ProtocolError, 'Archive outside requested range'
                end
                raise ProtocolError, 'Archive request limit' if work.size >= budget

                work << [target, callback.dup.force_encoding('UTF-8'), offset, size]
              end
            end
          end
          break if cursor >= limit

          raise ProtocolError, "Missing block #{cursor}" unless blocks.key?(cursor)

          while blocks.key?(cursor)
            yield cursor, blocks.delete(cursor)
            cursor += 1
          end
          raise ProtocolError, "Gap at block #{cursor}" unless blocks.empty?
        end
      end
    end

    class NFT < Service
      def owners(token_ids)
        results = invoke('ICRC-7', 'icrc7_owner_of', token_ids.map { |id| nat(id) })
        checked_batch(token_ids, results)
      end

      def transfer(items)
        batch('ICRC-7', 'icrc7_transfer', items) do |item|
          fields(item[:from_subaccount], item[:memo], item[:created_at_time])
            .merge('to' => account(item.fetch(:to)), 'token_id' => nat(item.fetch(:token_id)))
        end
      end

      def approve(items)
        batch('ICRC-37', 'icrc37_approve_tokens', items) do |item|
          info = fields(item[:from_subaccount], item[:memo], nil)
          info.merge!('spender' => account(item.fetch(:spender)), 'created_at_time' => nat(item.fetch(:created_at_time)),
                      'expires_at' => opt(item[:expires_at].nil? ? nil : nat(item[:expires_at])))
          { 'token_id' => nat(item.fetch(:token_id)), 'approval_info' => info }
        end
      end

      def revoke(items)
        batch('ICRC-37', 'icrc37_revoke_token_approvals', items) do |item|
          fields(item[:from_subaccount], item[:memo], item[:created_at_time])
            .merge('token_id' => nat(item.fetch(:token_id)), 'spender' => [account(item.fetch(:spender))])
        end
      end

      def transfer_from(items)
        batch('ICRC-37', 'icrc37_transfer_from', items) do |item|
          fields(item[:spender_subaccount], item[:memo], item[:created_at_time], 'spender_subaccount')
            .merge('from' => account(item.fetch(:from)), 'to' => account(item.fetch(:to)), 'token_id' => nat(item.fetch(:token_id)))
        end
      end

      private

      def batch(interface, method, items, &block)
        raise ArgumentError, 'Expected nonempty batch' unless items.is_a?(Array) && !items.empty?

        results = invoke(interface, method, items.map(&block))
        # ICRC-7 allows a prefix after a batch error. Never replay the suffix.
        if results.is_a?(Array) && results.size < items.size &&
           results.any? { |slot| slot.is_a?(Array) && slot.first&.dig('Err', 'GenericBatchError') }
          return results + Array.new(items.size - results.size) { [] }
        end

        checked_batch(items, results)
      end

      def checked_batch(items, results)
        raise ProtocolError, 'Unexpected batch response length' unless results.is_a?(Array) && results.size == items.size

        results
      end
    end
  end
end
