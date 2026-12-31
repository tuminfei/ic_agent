# frozen_string_literal: true

module IcAgent
  class PublicCanisters
    # Never expose the underlying actor. Only pinned query methods are dispatched.
    class Bridge
      def info
        query(:get_minter_info)
      end

      def known_utxos(account)
        raise ArgumentError, 'Expected Account' unless account.is_a?(Standards::Account)

        query(:get_known_utxos, account.to_h.merge('owner' => [account.owner]))
      end

      def deposit_fee
        query(:get_deposit_fee)
      end

      def deposit_status(id)
        query(:deposit_sol_status, id)
      end

      def withdrawal_status(id)
        case asset.details.fetch('bridge')
        when 'bitcoin' then query(:retrieve_btc_status_v2, { 'block_index' => id })
        when 'dogecoin' then query(:retrieve_doge_status, { 'block_index' => id })
        when 'ethereum' then ethereum_status(id)
        else raise ProtocolError, 'This status requires an update'
        end
      end

      def supported_tokens
        raise ProtocolError, 'Expected Ethereum Minter' unless asset.details['bridge'] == 'ethereum'

        info.fetch('supported_ckerc20_tokens').fetch(0)
      end

      def preview_withdrawal(amount:, recipient:)
        raise ArgumentError, 'Expected positive base units' unless amount.is_a?(Integer) && amount.positive?
        recipient = recipient.dup.freeze if recipient.is_a?(String)
        raise ArgumentError, 'Invalid address format or network' unless valid_recipient?(recipient)

        chain = asset.details.fetch('bridge')
        state = info
        fees = case chain
               when 'ethereum' then gas_estimate(state)
               when 'solana' then state.slice('withdrawal_fee', 'minimum_withdrawal_amount')
               else query(:estimate_withdrawal_fee, { 'amount' => [amount] })
               end
        network_fee = fee_estimate(chain, fees)
        ledger_fee = units(asset.ledger.fee)
        { estimated_bridge_fee: network_fee, asset: asset.symbol, amount: amount, recipient: recipient, fees: fees,
          ledger_fee: ledger_fee, ledger_fee_asset: asset.symbol,
          fee_asset: chain == 'ethereum' ? 'ckETH' : asset.symbol,
          limits: limits(chain, state),
          steps: withdrawal_steps(chain), executable: false }.freeze
      end

      private

      def units(value)
        raise ProtocolError, 'Invalid fee units' unless value.is_a?(Integer) && value >= 0

        value
      end

      def fee_estimate(chain, fees)
        raise ProtocolError, 'Invalid fee response' unless fees.is_a?(Hash)

        case chain
        when 'ethereum'
          total = units(fees['max_transaction_fee'])
          unless total == units(fees['max_fee_per_gas']) * units(fees['gas_limit'])
            raise ProtocolError, 'Inconsistent gas estimate'
          end
          total
        when 'solana' then units(fees['withdrawal_fee'])
        when 'bitcoin' then units(fees['bitcoin_fee']) + units(fees['minter_fee'])
        when 'dogecoin'
          if fees.keys == ['Err']
            error = fees.fetch('Err')
            return nil if error == { 'AmountTooHigh' => nil }
            if error.is_a?(Hash) && error.keys == ['AmountTooLow'] && error['AmountTooLow'].is_a?(Hash)
              units(error['AmountTooLow']['min_amount'])
              return nil
            end
          end
          raise ProtocolError, 'Fee estimate unavailable' unless fees.keys == ['Ok'] && fees['Ok'].is_a?(Hash)

          units(fees['Ok']['dogecoin_fee']) + units(fees['Ok']['minter_fee'])
        end
      end

      def ethereum_status(id)
        rows = query(:withdrawal_status, { 'ByWithdrawalId' => id })
        unless rows.size <= 1 && rows.all? { |row| row['withdrawal_id'] == id && row['token_symbol'] == asset.symbol }
          raise VerificationError, 'Withdrawal asset or ID mismatch'
        end

        rows
      end

      def limits(chain, state)
        case chain
        when 'bitcoin' then state.slice('min_confirmations', 'deposit_btc_min_amount', 'retrieve_btc_min_amount')
        when 'dogecoin' then state.slice('min_confirmations', 'deposit_doge_min_amount', 'retrieve_doge_min_amount')
        when 'solana' then state.slice('minimum_deposit_amount', 'minimum_withdrawal_amount')
        when 'ethereum'
          contract = asset.details['erc20_contract']
          return state.slice('minimum_withdrawal_amount') unless contract

          entries = state.fetch('minimum_deposit_amounts', []).first || []
          matches = entries.select { |entry| contract.casecmp?(entry.fetch('erc20_contract_address')) }
          raise VerificationError, 'Ambiguous token minimum' if matches.size > 1

          matches.empty? ? {} : matches.first.slice('minimum_deposit_amount')
        end
      end

      def withdrawal_steps(chain)
        approvals = asset.details['erc20_contract'] ? %i[approve_token approve_gas] : [:approve]
        actions = approvals.map { |name| [name, :update].freeze }
        actions << [:withdraw, :update].freeze
        actions << [:status, chain == 'solana' ? :update : :query].freeze
        actions.freeze
      end

      def query(name, *args)
        did = { 'bitcoin' => 'ckbtc', 'ethereum' => 'cketh', 'dogecoin' => 'ckdoge', 'solana' => 'cksol' }
        file = did.fetch(asset.details.fetch('bridge'))
        @reader ||= Reader.new(@agent, minter_id, File.read(File.join(__dir__, "../registry/#{file}.did")))
        raise ProtocolError, 'Unsupported query for asset' unless @reader.respond_to?(name)

        @reader.invoke(name, *args).fetch(0)
      end

      def eth_ledger(state)
        ledger = @assets.fetch('ckETH').details.fetch('ledger')
        raise VerificationError, 'Wrong ckETH ledger' unless state['cketh_ledger_id'] == [ledger]

        ledger
      end

      def gas_estimate(state)
        eth_ledger(state)

        options = []
        if asset.details['erc20_contract']
          verify_token(state)
          options << { 'ckerc20_ledger_id' => asset.details.fetch('ledger') }
        end
        query(:eip_1559_transaction_price, options)
      end

      def verify_token(state)
        id = asset.details.fetch('ledger')
        contract = asset.details.fetch('erc20_contract')
        tokens = state.fetch('supported_ckerc20_tokens').first || []
        valid = tokens.one? do |token|
          token['ledger_canister_id'] == id && token['ckerc20_token_symbol'] == asset.symbol &&
            contract.casecmp?(token.fetch('erc20_contract_address'))
        end
        raise VerificationError, 'Unrecognized token mapping' unless valid

        reader = Reader.new(@agent, @orchestrator, File.read(File.join(__dir__, '../registry/lso.did')))
        args = { 'chain_id' => asset.details.fetch('chain_id'), 'address' => contract }
        ids = reader.invoke(:canister_ids, args).first.first
        unless ids && ids['ledger'] == [id] && ids['index'] == [asset.details.fetch('index')]
          raise VerificationError, 'Orchestrator mismatch'
        end
      end
    end
  end
end

module IcAgent
  class PublicCanisters
    class Bridge
      # Minter observations only. A transaction state is not a settlement proof.
      def transfer_status(operation:, block_index:)
        raise ArgumentError unless block_index.is_a?(Integer) && block_index.between?(0, 2**64 - 1)

        chain = asset.details.fetch('bridge')
        case operation
        when :withdrawal
          raise ProtocolError, 'No read-only withdrawal status' if chain == 'solana'
          id_ledger = asset.details.fetch('ledger')
          if chain == 'ethereum'
            details = info
            id_ledger = eth_ledger(details)
            verify_token(details) if asset.details.key?('erc20_contract')
          end
          raw = withdrawal_status(block_index)
          state = chain == 'ethereum' ? raw.first&.fetch('status') : raw
        when :deposit
          raise ProtocolError, 'Expected a Solana deposit ID' unless chain == 'solana'
          raw = state = deposit_status(block_index)
        else
          raise ArgumentError, 'Unsupported bridge operation'
        end
        missing = chain == 'ethereum' && raw.empty?
        raise ProtocolError unless missing || (state.is_a?(Hash) && state.size == 1)

        Ractor.make_shareable({ operation: operation, id: block_index, ledger: asset.details.fetch('ledger'),
                                id_kind: id_ledger ? :burn_index : :deposit_id, id_ledger: id_ledger,
                                minter: minter_id, state: state ? state.keys.first : 'Unknown', raw: raw })
      end
    end
  end
end
