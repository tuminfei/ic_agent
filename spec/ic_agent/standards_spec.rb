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

  it 'models expected allowance, expiry, fees and failed debits' do
    now = 1
    balance = 100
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
        next reply('Err' => 'AllowanceChanged') if arg['expected_allowance'] != [allowance]

        allowance = arg['amount']
        expiry = arg['expires_at'].first
        balance -= 1
      when 'icrc2_transfer_from'
        debit = arg['amount'] + 1
        next reply('Err' => 'InsufficientAllowance') if now >= expiry || debit > allowance

        allowance -= debit
        balance -= debit
      end
      reply('Ok' => 1)
    end
    approve = { spender: recipient, amount: 12, expected_allowance: 0, expires_at: 10 }
    expect(ledger.approve(**approve)).to have_key('Ok')
    expect(ledger.approve(**approve)).to have_key('Err')
    expect(ledger.transfer_from(from: owner, to: recipient, amount: 9)).to have_key('Ok')
    expect(ledger.allowance(owner: owner, spender: recipient)['allowance']).to eq(2)
    expect(ledger.transfer_from(from: owner, to: recipient, amount: 2)).to have_key('Err')
    now = 10
    expect(ledger.transfer_from(from: owner, to: recipient, amount: 1)).to have_key('Err')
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

  it 'preserves NFT approval, transfer and revocation results by index' do
    nft = described_class::NFT.new(agent, id)
    approved = false
    owners = [owner.to_h, owner.to_h]
    allow(agent).to receive(:query_raw).and_return(reply(owners.map { |item| [item] }))
    expect(nft.owners([0, 1])).to eq([[owner.to_h], [owner.to_h]])
    allow(agent).to receive(:update_raw) do |_, method, hex, _, _|
      items = argument('ICRC-37', method, hex)
      reply(items.map do |arg|
        index = arg['token_id']
        case method
        when 'icrc37_approve_tokens' then approved = true
        when 'icrc37_revoke_token_approvals' then approved = false
        when 'icrc37_transfer_from'
          next [{ 'Err' => { 'Unauthorized' => nil } }] unless approved && index.zero?

          owners[index] = arg['to']
        end
        [{ 'Ok' => index }]
      end)
    end
    items = [0, 1].map { |token_id| { token_id: token_id, from: owner, to: recipient } }
    expect(nft.transfer_from(items).first.first).to have_key('Err')
    nft.approve([{ token_id: 0, spender: recipient, created_at_time: 1 }])
    expect(nft.transfer_from(items).map { |v| v.first.keys.first }).to eq(%w[Ok Err])
    nft.revoke([{ token_id: 0, spender: recipient }])
    expect(nft.transfer_from(items).first.first).to have_key('Err')
    expect(owners).to eq([recipient.to_h, owner.to_h])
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
