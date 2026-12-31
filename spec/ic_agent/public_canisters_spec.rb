# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe 'Public canister directory' do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, instance_double(IcAgent::Client)) }
  let(:catalog) { IcAgent::PublicCanisters.new(agent, network: :ic) }

  it 'isolates the network, registered asset, agent and source chain' do
    expect { IcAgent::PublicCanisters.new(agent, network: :testnet) }.to raise_error(ArgumentError)
    expect { catalog.assets.fetch('ckUSDT') }.to raise_error(ArgumentError)
    expect { catalog.assets.fetch('ckUSDT', chain_id: 11_155_111) }.to raise_error(ArgumentError)
    expect { catalog.assets.fetch('ckETH', chain_id: 1) }.to raise_error(ArgumentError)
    expect { catalog.assets.fetch('ckTEST') }.to raise_error(KeyError)
    foreign = IcAgent::PublicCanisters.new(nil, network: :ic).assets.fetch('ckBTC')
    expect { catalog.bridges.for_asset(foreign) }.to raise_error(ArgumentError)
    expect { catalog.bridges.for_asset(catalog.assets.fetch('ICP')) }.to raise_error(ArgumentError)
  end

  it 'does not inspect caller credentials through the catalog' do
    directory = IcAgent::PublicCanisters.new('private-adapter', network: :ic)
    asset = directory.assets.fetch('ckBTC')
    [directory, directory.assets, directory.bridges, asset, asset.index, directory.bridges.for_asset(asset)].each do |item|
      expect(item.inspect).not_to include('private-adapter')
    end
  end

  it 'loads the fourteen certified DID snapshots without discovery' do
    data = JSON.parse(File.read('docs/protocol/public-canisters-1.9.json'))
    %w[ckbtc cketh ckdoge cksol lso index icp_index bitcoin sns_wasm cmc xrc evm solana llm].zip(data.fetch('certified_candid_service')).each do |name, row|
      did = File.read("lib/ic_agent/public_canisters/registry/#{name}.did")
      expect(Digest::SHA256.hexdigest(did)).to eq(row.fetch('mainnet_sha256'))
      expect(IcAgent::Actor.new(agent, row.fetch('canister'), did).did_source).to be_truthy
    end
    expect { IcAgent::Actor.new(agent, 'aaaaa-aa', 'type A = nat type B = A; service : { f : () -> (B) }') }
      .to raise_error(IcAgent::Ast::ParseError)
  end
end

RSpec.describe IcAgent::PublicCanisters do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, instance_double(IcAgent::Client)) }
  let(:catalog) { described_class.new(agent, network: :ic) }

  it 'resolves only reviewed mainnet mappings and separates chains' do
    expect { described_class.new(agent, network: :local) }.to raise_error(ArgumentError)
    expect { catalog.assets.fetch('ckUSDT') }.to raise_error(ArgumentError)
    expect { catalog.assets.fetch('ckUSDT', chain_id: 11155111) }.to raise_error(ArgumentError)
    expect { catalog.assets.fetch('ckFake') }.to raise_error(KeyError)
    expect { catalog.bridges.for_asset(catalog.assets.fetch('ICP')) }.to raise_error(ArgumentError)
    tokens = catalog.assets.symbols.map do |symbol|
      catalog.assets.fetch(symbol, chain_id: %w[ICP TCYCLES ckBTC ckETH ckDOGE ckSOL].include?(symbol) ? nil : 1)
    end
    expect(tokens.size).to eq(18)
    ids = tokens.flat_map { |a| a.details.fetch_values('ledger', 'index') }
    expect(ids.uniq.size).to eq(36)
    expect(tokens.count { |a| a.details['erc20_contract'] }).to eq(12)
    expect(tokens.map(&:details)).to all(be_frozen)
    minters = tokens.filter_map { |a| catalog.bridges.for_asset(a).minter_id if a.details['bridge'] }
    expect(minters.uniq.size).to eq(4)
    expect(minters.count('sv3dd-oaaaa-aaaar-qacoa-cai')).to eq(13)
    %i[rpc system governance oracle ai].each do |group|
      dir = catalog.public_send(group)
      dir.names.each { |name| ids << dir.fetch(name).fetch('canister') }
      expect { dir.fetch(:unknown) }.to raise_error(KeyError)
    end
    (ids + minters).each { |id| expect(IcAgent::Principal.from_str(id).to_str).to eq(id) }
  end
end
