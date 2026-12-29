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
        when 'ethereum' then query(:withdrawal_status, { 'ByWithdrawalId' => id })
        else raise ProtocolError, 'This status requires an update'
        end
      end

      def supported_tokens
        raise ProtocolError, 'Expected Ethereum Minter' unless asset.details['bridge'] == 'ethereum'

        info.fetch('supported_ckerc20_tokens').fetch(0)
      end

      def preview_withdrawal(amount:, recipient:)
        raise ArgumentError, 'Expected positive base units' unless amount.is_a?(Integer) && amount.positive?
        raise ArgumentError, 'Expected recipient' unless recipient.is_a?(String) && !recipient.strip.empty?

        chain = asset.details.fetch('bridge')
        if chain == 'ethereum' && !recipient.match?(/\A0x[0-9a-fA-F]{40}\z/)
          raise ArgumentError, 'Invalid address format'
        end
        state = info
        fees = case chain
               when 'ethereum' then gas_estimate(state)
               when 'solana' then state.slice('withdrawal_fee', 'minimum_withdrawal_amount')
               else query(:estimate_withdrawal_fee, { 'amount' => [amount] })
               end
        { asset: asset.symbol, amount: amount, recipient: recipient.dup.freeze, fees: fees,
          ledger_fee: asset.ledger.fee, fee_asset: chain == 'ethereum' ? 'ckETH' : asset.symbol,
          limits: state.select { |key, _| key.include?('min_amount') || key.start_with?('minimum_', 'min_confirmations') },
          steps: withdrawal_steps(chain), executable: false }.freeze
      end

      private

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

      def gas_estimate(state)
        eth = @assets.fetch('ckETH')
        raise VerificationError, 'Wrong ckETH ledger' unless state['cketh_ledger_id'] == [eth.details.fetch('ledger')]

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
