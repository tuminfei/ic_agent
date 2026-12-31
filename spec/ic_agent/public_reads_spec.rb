# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Pinned public queries' do
  let(:agent) { double('query only') }
  let(:catalog) { IcAgent::PublicCanisters.new(agent, network: :ic) }
  let(:account) { IcAgent::Standards::Account.new('2vxsx-fae') }
  let(:asset) { catalog.assets.fetch('ckUSDT', chain_id: 1) }
  let(:bridge) { catalog.bridges.for_asset(asset) }
  let(:index) { asset.index }
  let(:row) { asset.details }
  let(:token) do
    { 'ledger_canister_id' => row['ledger'], 'ckerc20_token_symbol' => asset.symbol,
      'erc20_contract_address' => row['erc20_contract'] }
  end
  let(:answers) do
    { 'ledger_id' => row['ledger'], 'icrc1_fee' => 2, 'icrc1_decimals' => 6,
      'get_minter_info' => { 'supported_ckerc20_tokens' => [[token]],
                             'cketh_ledger_id' => [catalog.assets.fetch('ckETH').details['ledger']] },
      'canister_ids' => [{ 'ledger' => [row['ledger']], 'index' => [row['index']] }],
      'eip_1559_transaction_price' => { 'max_fee_per_gas' => 21, 'gas_limit' => 2, 'max_transaction_fee' => 42 } }
  end

  before do
    allow(agent).to receive(:query_raw) do |id, method, hex, _types, route|
      expect(id).to eq(route)
      expect(hex).to start_with('4449444c')
      [{ 'value' => answers.fetch(method) }]
    end
  end

  def page(*ids)
    { 'Ok' => { 'balance' => 1, 'transactions' => ids.map { |id| { 'id' => id } }, 'oldest_tx_id' => [0] } }
  end

  it 'checks sync, account type, exclusive cursors, budgets and the ledger' do
    answers.merge!('status' => { 'num_blocks_synced' => 12 }, 'list_subaccounts' => [],
                   'get_account_transactions' => page(5, 2))
    expect(index.synced_blocks).to eq(12)
    expect(index.subaccounts(account.owner)).to eq([])
    expect(index.transactions(account).next_cursor).to eq(2)
    expect { index.transactions('legacy address') }.to raise_error(ArgumentError)
    expect { index.transactions(account, limit: 1) }.to raise_error(IcAgent::ProtocolError)
    expect { index.each_transaction(account, max_pages: 1).to_a }.to raise_error(IcAgent::ProtocolError, /limit/)
    expect { index.each_transaction(account).to_a }.to raise_error(IcAgent::ProtocolError, /order/)
    answers['get_account_transactions'] = page(0)
    expect(index.each_transaction(account).to_a).to eq([{ 'id' => 0 }])
    answers['ledger_id'] = 'aaaaa-aa'
    expect { index.synced_blocks }.to raise_error(IcAgent::VerificationError)
    expect { catalog.assets.fetch('ICP').index.subaccounts(account.owner) }.to raise_error(IcAgent::ProtocolError)
  end

  it 'checks both mappings before quoting gas' do
    args = { amount: 123, recipient: '0x' + 'a' * 40 }
    answers['icrc1_supported_standards'] = [{ 'name' => 'ICRC-1' }]
    expect(asset.supported_standards.first.fetch('name')).to eq('ICRC-1')
    expect(asset.decimals).to eq(6)
    expect(bridge.supported_tokens).to eq([token])
    expect(bridge.preview_withdrawal(**args)).to include(executable: false, ledger_fee: 2, estimated_bridge_fee: 42, fee_asset: 'ckETH')
    expect { bridge.preview_withdrawal(**args.merge(recipient: 'oops')) }.to raise_error(ArgumentError)
    answers['canister_ids'] = []
    expect { bridge.preview_withdrawal(**args) }.to raise_error(IcAgent::VerificationError, /Orchestrator/)
    token['erc20_contract_address'] = 'wrong'
    expect { bridge.preview_withdrawal(**args) }.to raise_error(IcAgent::VerificationError, /token/)
    answers['get_minter_info']['cketh_ledger_id'] = []
    expect { bridge.preview_withdrawal(**args) }.to raise_error(IcAgent::VerificationError, /ckETH/)
  end

  it 'routes status and fee methods through their individual query signatures' do
    %w[ckBTC ckDOGE ckETH ckSOL].each do |symbol|
      reader = catalog.bridges.for_asset(catalog.assets.fetch(symbol))
      case symbol
      when 'ckSOL'
        answers['get_minter_info']['withdrawal_fee'] = 13
        answers['deposit_sol_status'] = :unknown
        expect(reader.deposit_status(1)).to eq(:unknown)
        expect { reader.withdrawal_status(1) }.to raise_error(IcAgent::ProtocolError)
      when 'ckETH'
        answers['withdrawal_status'] = []
        expect(reader.withdrawal_status(1)).to eq([])
      else
        fee = symbol == 'ckBTC' ? { 'bitcoin_fee' => 3, 'minter_fee' => 4 } :
          { 'Ok' => { 'dogecoin_fee' => 5, 'minter_fee' => 6 } }
        answers.merge!('get_known_utxos' => [], 'get_deposit_fee' => 10, 'estimate_withdrawal_fee' => fee,
                       'retrieve_btc_status_v2' => :btc, 'retrieve_doge_status' => :doge)
        expect(reader.known_utxos(account)).to eq([])
        expect(reader.deposit_fee).to eq(10) if symbol == 'ckBTC'
        expect(reader.withdrawal_status(1)).to eq(symbol == 'ckBTC' ? :btc : :doge)
        expect { reader.deposit_status(1) }.to raise_error(IcAgent::ProtocolError)
      end
      address = { 'ckETH' => '0x' + '1' * 40, 'ckSOL' => '1' * 32,
                  'ckBTC' => '1BoatSLRHtKNngkdXEeobR76b53LETtpyT', 'ckDOGE' => 'D5EQRCnPMXmRvUoZwC7gu7fYspean3PQ9a' }
      estimate = { 'ckBTC' => 7, 'ckDOGE' => 11, 'ckSOL' => 13, 'ckETH' => 42 }
      plan = reader.preview_withdrawal(amount: 100, recipient: address.fetch(symbol))
      expect(plan).to include(executable: false, estimated_bridge_fee: estimate.fetch(symbol), fee_asset: symbol,
                              ledger_fee: 2, ledger_fee_asset: symbol)
    end
  end

  it 'retains Dogecoin business errors and rejects inconsistent ETH gas totals' do
    doge = catalog.bridges.for_asset(catalog.assets.fetch('ckDOGE'))
    [{ 'AmountTooLow' => { 'min_amount' => 1_000 } }, { 'AmountTooHigh' => nil }].each do |error|
      answers['estimate_withdrawal_fee'] = { 'Err' => error }
      plan = doge.preview_withdrawal(amount: 10, recipient: 'D5EQRCnPMXmRvUoZwC7gu7fYspean3PQ9a')
      expect(plan).to include(estimated_bridge_fee: nil, fees: { 'Err' => error }, executable: false)
    end
    answers['eip_1559_transaction_price']['max_transaction_fee'] = 1
    expect { bridge.preview_withdrawal(amount: 1, recipient: '0x' + 'a' * 40) }.to raise_error(IcAgent::ProtocolError)
  end

  it 'distinguishes the ckETH fee burn from the token burn and checks both ledgers' do
    answers['withdrawal_status'] = [{ 'token_symbol' => 'ckUSDT', 'withdrawal_id' => 9, 'status' => { 'Pending' => nil } }]
    eth = catalog.assets.fetch('ckETH')
    expect(bridge.transfer_status(operation: :withdrawal, block_index: 9))
      .to include(id_ledger: eth.details.fetch('ledger'), ledger: row.fetch('ledger'), id_kind: :burn_index)
    answers['get_minter_info']['cketh_ledger_id'] = []
    [bridge, catalog.bridges.for_asset(eth)].each do |reader|
      expect { reader.transfer_status(operation: :withdrawal, block_index: 9) }.to raise_error(IcAgent::VerificationError, /ckETH/)
    end
  end

  it 'binds the shared Ethereum withdrawal ID to the selected asset' do
    detail = { 'token_symbol' => 'ckUSDT', 'withdrawal_id' => 9 }
    answers['withdrawal_status'] = [detail]
    expect(bridge.withdrawal_status(9)).to eq([detail])
    expect { bridge.withdrawal_status(8) }.to raise_error(IcAgent::VerificationError)
    detail['token_symbol'] = 'ckETH'
    expect { bridge.withdrawal_status(9) }.to raise_error(IcAgent::VerificationError)
  end

  it 'keeps ETH wei and other contracts out of token limits' do
    entries = [{ 'erc20_contract_address' => row['erc20_contract'].upcase, 'minimum_deposit_amount' => 42 },
               { 'erc20_contract_address' => 'another', 'minimum_deposit_amount' => 33 }]
    answers['get_minter_info'].merge!('minimum_withdrawal_amount' => [10**18], 'minimum_deposit_amounts' => [entries])
    plan = bridge.preview_withdrawal(amount: 100, recipient: '0x' + 'a' * 40)
    expect(plan[:limits]).to eq('minimum_deposit_amount' => 42)
    expect(plan[:ledger_fee_asset]).to eq('ckUSDT')
  end

  it 'rejects contradictions between history and its oldest known transaction' do
    answers['get_account_transactions'] = page(2)
    answers['get_account_transactions']['Ok']['oldest_tx_id'] = [3]
    expect { index.transactions(account) }.to raise_error(IcAgent::ProtocolError)
    answers['get_account_transactions'] = page
    expect { index.transactions(account, start: 2) }.to raise_error(IcAgent::ProtocolError)
    expect(index.transactions(account, start: 0).transactions).to be_empty
  end
end
