# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Standards do
  let(:agent) { instance_double(IcAgent::Agent) }
  let(:id) { 'ryjl3-tyaaa-aaaaa-aaaba-cai' }
  let(:owner) { described_class::Account.new('2vxsx-fae') }
  let(:recipient) { described_class::Account.new('aaaaa-aa', subaccount: "\x01".b * 32) }
  let(:ledger) { described_class::Ledger.new(agent, id) }

  def reply(value)
    [{ 'value' => value }]
  end

  def argument(interface, name, encoded)
    _, types, = IcAgent::Interface.new(interface).signature(name)
    IcAgent::Candid.decode(encoded, types).first.fetch('value')
  end

  it 'round trips every supported ledger argument and enforces integer units' do
    amount = 2**90
    balance = amount + 4
    credited = 0
    seen = {}
    allow(agent).to receive(:query_raw) do |_, method, hex, _, _|
      case method
      when 'icrc1_balance_of'
        arg = argument('ICRC-1', method, hex)
        reply(arg['owner'] == owner.owner ? balance : credited)
      when 'icrc1_fee' then reply(2)
      when 'icrc1_metadata' then reply([['icrc1:decimals', { 'Nat' => 8 }]])
      end
    end
    allow(agent).to receive(:update_raw) do |_, method, hex, _, _|
      args = argument('ICRC-1', method, hex)
      expect(args['to']).to eq(recipient.to_h)
      if seen[hex]
        reply('Err' => { 'Duplicate' => { 'duplicate_of' => 1 } })
      elsif balance < args['amount'] + 2
        reply('Err' => { 'InsufficientFunds' => { 'balance' => balance } })
      else
        balance -= args['amount'] + 2
        credited += args['amount']
        seen[hex] = true
        reply('Ok' => 1)
      end
    end
    expect(ledger.metadata.first.last).to eq('Nat' => 8)
    expect(ledger.fee).to eq(2)
    expect(ledger.balance_of(owner)).to eq(amount + 4)
    expect { ledger.transfer(to: recipient, amount: 0.1) }.to raise_error(ArgumentError)
    expect { described_class::Account.new(id, subaccount: 'x') }.to raise_error(ArgumentError)
    args = { to: recipient, amount: amount, created_at_time: 1 }
    expect(ledger.transfer(**args)).to eq('Ok' => 1)
    expect(ledger.transfer(**args)['Err']).to have_key('Duplicate')
    expect(ledger.transfer(**args.merge(created_at_time: 2))['Err']).to have_key('InsufficientFunds')
    expect([ledger.balance_of(owner), ledger.balance_of(recipient)]).to eq([2, amount])
  end

  it 'keeps a multi-byte amount and non-ASCII memo and subaccount binary' do
    account = described_class::Account.new('2vxsx-fae', subaccount: "\xff".b * 32)
    expect(agent).to receive(:update_raw).once do |_, method, hex, _, _|
      args = argument('ICRC-1', method, hex)
      expect(args).to include('to' => account.to_h, 'memo' => [[0, 255]], 'amount' => 2**90,
                              'fee' => [2], 'created_at_time' => [10])
      reply('Ok' => 1)
    end
    expect(ledger.transfer(to: account, amount: 2**90, memo: "\x00\xff".b, fee: 2, created_at_time: 10)).to eq('Ok' => 1)
  end

  it 'models expected allowance, expiry, fees and failed debits' do
    now = 1
    balance = 100
    credited = 0
    allowance = 0
    expiry = 0
    allow(agent).to receive(:query_raw) do |_, method, hex, _, _|
      expect(argument('ICRC-2', method, hex)['spender']).to eq(recipient.to_h)
      reply('allowance' => (now < expiry ? allowance : 0), 'expires_at' => [expiry])
    end
    allow(agent).to receive(:update_raw) do |_, method, hex, _, _|
      arg = argument('ICRC-2', method, hex)
      case method
      when 'icrc2_approve'
        expect(arg.fetch('spender')).to eq(recipient.to_h)
        next reply('Err' => { 'AllowanceChanged' => { 'current_allowance' => allowance } }) if arg['expected_allowance'] != [allowance]

        allowance = arg['amount']
        expiry = arg['expires_at'].first
        balance -= 1
      when 'icrc2_transfer_from'
        expect(arg).to include('from' => owner.to_h, 'to' => recipient.to_h)
        debit = arg['amount'] + 1
        next reply('Err' => { 'InsufficientAllowance' => { 'allowance' => now < expiry ? allowance : 0 } }) if now >= expiry || debit > allowance

        allowance -= debit
        balance -= debit
        credited += arg.fetch('amount')
      end
      reply('Ok' => 1)
    end
    approve = { spender: recipient, amount: 12, expected_allowance: 0, expires_at: 10 }
    expect(ledger.approve(**approve)).to have_key('Ok')
    expect([balance, credited, allowance]).to eq([99, 0, 12])
    expect(ledger.approve(**approve)).to have_key('Err')
    expect([balance, credited, allowance]).to eq([99, 0, 12])
    expect(ledger.transfer_from(from: owner, to: recipient, amount: 9)).to have_key('Ok')
    expect([balance, credited, allowance]).to eq([89, 9, 2])
    expect(ledger.allowance(owner: owner, spender: recipient)['allowance']).to eq(2)
    expect(ledger.transfer_from(from: owner, to: recipient, amount: 2)).to have_key('Err')
    expect([balance, credited, allowance]).to eq([89, 9, 2])
    now = 10
    expect(ledger.transfer_from(from: owner, to: recipient, amount: 1)).to have_key('Err')
    expect([balance, credited, allowance]).to eq([89, 9, 2])
    expect(ledger.allowance(owner: owner, spender: recipient)['allowance']).to eq(0)
    expect(balance).to eq(89)
  end

  it 'routes management operations and blocks unsupported operations' do
    management = described_class::Management.new(agent)
    expect(agent).to receive(:update_raw).with('aaaaa-aa', 'stop_canister', anything, [], id).and_return([])
    expect(management.call('stop_canister', { 'canister_id' => id })).to be_nil
    expect(agent).to receive(:query_raw).with('aaaaa-aa', 'list_canisters', anything, anything, kind_of(IcAgent::Subnet))
                                        .and_return(reply([]))
    expect(management.call('list_canisters', subnet: id)).to eq([])
    expect { management.call('raw_rand') }.to raise_error(IcAgent::ProtocolError)
  end

  it 'preserves cycles withdrawal errors and units' do
    cycles = described_class::CyclesLedger.new(agent, id)
    expect(agent).to receive(:update_raw).once do |_, method, hex, _, _|
      arg = argument('cycles-ledger', method, hex)
      expect(arg['amount']).to eq(2**100)
      reply('Err' => { 'InsufficientFunds' => { 'balance' => 5 } })
    end
    expect(cycles.withdraw(to: id, amount: 2**100)['Err']).to have_key('InsufficientFunds')
    expect { cycles.withdraw(to: id, amount: -1) }.to raise_error(ArgumentError)
  end

  it 'orders responses from two archives and rejects repeated pages' do
    blocks = described_class::Blocks.new(agent, id)
    callbacks = [0, 1].map do |i|
      { 'args' => [{ 'start' => i, 'length' => 1 }], 'callback' => [i.zero? ? id : owner.owner, 'history'] }
    end
    page = { 'log_length' => 3, 'blocks' => [{ 'id' => 2, 'block' => 2 }], 'archived_blocks' => callbacks }
    allow(agent).to receive(:query_raw) do |_, method, hex, _, _|
      next reply(page) if method == 'icrc3_get_blocks'

      index = argument('ICRC-3', 'icrc3_get_blocks', hex).first.fetch('start')
      reply('blocks' => [{ 'id' => index, 'block' => index }], 'archived_blocks' => [])
    end
    expect(blocks.each_block(start: 0, length: 4).to_a).to eq([[0, 0], [1, 1], [2, 2]])
    callbacks << callbacks.first
    expect { blocks.each_block(start: 0, length: 3).to_a }.to raise_error(IcAgent::ProtocolError, /Repeated/)
    page.replace('log_length' => 0, 'blocks' => [], 'archived_blocks' => [])
    expect(blocks.each_block(start: 0, length: 4).to_a).to eq([])
  end

  it 'keeps completed entries and a batch error without resubmitting the missing suffix' do
    nft = described_class::NFT.new(agent, id)
    items = 4.times.map { |i| { token_id: i, to: recipient } }
    error = { 'Err' => { 'GenericBatchError' => { 'error_code' => 7, 'message' => 'stopped' } } }
    prefix = [[{ 'Ok' => 1 }], [], [error]]
    expect(agent).to receive(:update_raw).once.and_return(reply(prefix))
    expect(nft.transfer(items)).to eq(prefix + [[]])
    expect(agent).to receive(:query_raw).and_return(reply([[], []]))
    expect { nft.owners([0]) }.to raise_error(IcAgent::ProtocolError)
  end

  it 'refuses a stale ledger page that would silently truncate a requested range' do
    blocks = described_class::Blocks.new(agent, id)
    first = { 'log_length' => 2, 'blocks' => [{ 'id' => 0, 'block' => 0 }], 'archived_blocks' => [] }
    stale = { 'log_length' => 1, 'blocks' => [], 'archived_blocks' => [] }
    expect(agent).to receive(:query_raw).twice.and_return(reply(first), reply(stale))
    expect { blocks.each_block(start: 0, length: 2, page_size: 1).to_a }.to raise_error(IcAgent::ProtocolError, /block 1/)
  end

  it 'preserves cycles withdrawal receipts and fee blocks on partial failure' do
    cycles = described_class::CyclesLedger.new(agent, id)
    results = [{ 'Ok' => 1 }] + [[], [3]].map do |fee|
      { 'Err' => { 'FailedToWithdraw' => { 'fee_block' => fee, 'rejection_code' => { 'CanisterReject' => nil },
                                          'rejection_reason' => 'declined' } } }
    end
    results.each do |result|
      expect(agent).to receive(:update_raw).once do |_, method, hex, types, _|
        expect(argument('cycles-ledger', method, hex)).to include('amount' => 100, 'to' => id)
        data = IcAgent::Candid.encode([{ type: types.first, value: result }])
        IcAgent::Candid.decode(data, types)
      end
      expect(cycles.withdraw(to: id, amount: 100)).to eq(result)
    end
  end

  it 'distinguishes revocation from transfer and tracks approvals by owner, spender and token' do
    nft = described_class::NFT.new(agent, id)
    approvals = {}
    owners = [owner.to_h, owner.to_h]
    allow(agent).to receive(:query_raw) do |_, method, hex, _, _|
      reply(argument('ICRC-7', method, hex).map { |token| [owners.fetch(token)] })
    end
    allow(agent).to receive(:update_raw) do |_, method, hex, _, _|
      reply(argument('ICRC-37', method, hex).map do |arg|
        token = arg.fetch('token_id')
        key = [token, owners.fetch(token), recipient.to_h]
        case method
        when 'icrc37_approve_tokens'
          expect(arg.fetch('approval_info').fetch('spender')).to eq(recipient.to_h)
          approvals[key] = true
        when 'icrc37_revoke_token_approvals'
          expect(arg.fetch('spender')).to eq([recipient.to_h])
          expect(approvals.delete(key)).to be(true)
        when 'icrc37_transfer_from'
          expect(arg.fetch('from')).to eq(owners.fetch(token))
          next [{ 'Err' => { 'Unauthorized' => nil } }] unless approvals.delete(key)

          owners[token] = arg.fetch('to')
        end
        [{ 'Ok' => token }]
      end)
    end
    items = [0, 1].map { |token_id| { token_id: token_id, from: owner, to: recipient } }
    expect(nft.owners([0, 1])).to eq([[owner.to_h], [owner.to_h]])
    expect(nft.transfer_from(items).first.first).to have_key('Err')
    nft.approve([0, 1].map { |token_id| { token_id: token_id, spender: recipient, created_at_time: 1 } })
    nft.revoke([{ token_id: 1, spender: recipient }])
    expect(nft.transfer_from(items).map { |v| v.first.keys.first }).to eq(%w[Ok Err])
    expect(nft.owners([0, 1])).to eq([[recipient.to_h], [owner.to_h]])
  end

  it 'decodes missing governance data and rejects unsupported updates' do
    governance = described_class::Governance.new(agent, id)
    expect(agent).to receive(:query_raw).once do |_, _, _, types, _|
      IcAgent::Candid.decode('4449444c016e7f010000', types)
    end
    expect(governance.query('get_proposal_info', 1)).to eq([])
    expect { governance.query('manage_neuron', {}) }.to raise_error(IcAgent::ProtocolError)
  end
end

RSpec.describe IcAgent::Interface do
  it 'round trips the nested settings type table with binary field labels' do
    method = 'provisional_create_canister_with_cycles'
    _, types, = described_class.new('ic').signature(method)
    options = %w[amount settings specified_id sender_canister_version].to_h { |key| [key, []] }
    bytes = IcAgent::Candid.encode_bytes([{ type: types.first, value: options }])
    expect(IcAgent::Candid.decode_bytes(bytes, types).first.fetch('value')).to eq(options)
  end
end

RSpec.describe IcAgent::Common do
  it 'routes pinned calls through the original agent and keeps the legacy actor' do
    agent = instance_double(IcAgent::Agent)
    allow(IcAgent::Agent).to receive(:new).and_return(agent)
    management = described_class::Management.new
    expect(agent).to receive(:update_raw).with('aaaaa-aa', 'stop_canister', anything, [], '2vxsx-fae').and_return([])
    expect(management.call(:stop_canister, { 'canister_id' => '2vxsx-fae' })).to be_nil
    governance = described_class::Governance.new
    expect(agent).to receive(:query_raw).with(described_class::Governance::CANISTER_ID, 'get_neuron_ids',
                                              anything, anything, anything).twice.and_return([{ 'value' => [42] }])
    expect(governance.query(:get_neuron_ids)).to eq([42])
    expect(governance.canister.get_neuron_ids).to eq([[42]])
    expect(governance.canister).not_to respond_to(:manage_neuron)
    expect { governance.canister.invoke(:manage_neuron, {}) }.to raise_error(IcAgent::ProtocolError)
    expect { governance.query(:manage_neuron, {}) }.to raise_error(IcAgent::ProtocolError)
  end
end

RSpec.describe IcAgent::Interface do
  it 'shares only immutable schema data between instances' do
    first, second = Array.new(2) { described_class.new('ICRC-1') }
    methods = first.instance_variable_get(:@methods)
    expect(second.instance_variable_get(:@methods)).to equal(methods)
    expect(methods.fetch('icrc1_balance_of')).to be_frozen
    first.signature('icrc1_balance_of')[1].clear
    expect(second.signature('icrc1_balance_of')[1].size).to eq(1)
  end
end
