# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'DID schema compatibility' do
  let(:nodes) { IcAgent::Ast::Nodes }
  let(:parser) { IcAgent::Ast::Parser.new }
  let(:did) do
    <<~DID
      type Entry = record { id : nat; title : text };
      type Result = variant { ok : Entry; err : text };
      service : {
        read : (nat) -> (Result) query;
      }
    DID
  end

  it 'preserves declaration names, references and method metadata in writer projections' do
    root = parser.parse(did)
    expect(parser.ic_type_names).to eq(%w[Entry Result])
    entry, result = parser.ic_types_obj
    expect(entry).to include('type_root_opt_code' => 'record', 'type_child_item_keys' => %w[id title])
    expect(result).to include('type_root_opt_code' => 'variant', 'type_child_item_values' => ['Entry'])
    writer = IcAgent::Ast::Writer.new(root)
    expect(writer.write(:tree)).to equal(root)
    expect(writer.write(:array).flatten).to include(:did_file, :type_declaration, :ic_service_method_name)
    expect(writer.write).to include('type Result', 'type Entry')
    actor = IcAgent::Actor.new(nil, 'a', did)
    expect(actor.send(:service_param_child, parser, 'Result')).to eq(['Entry'])
    expect(actor.send(:service_param_child, parser, 'vec Entry')).to eq(['Entry'])
    expect { actor.send(:service_param_child, parser, 'Missing') }.to raise_error(IcAgent::ValueError)
  end

  it 'keeps statement and declaration type labels compatible for binary schema selection' do
    { Single: 'single', Record: 'record', Variant: 'variant', Func: 'func',
      Opt: 'opt', Vec: 'vec', Other: 'Entry' }.each do |name, opcode|
      pair = %w[BaseType IcBaseType].map do |prefix|
        nodes.const_get("#{prefix}#{name}").new('Entry', 0...5, [])
      end
      expect(pair.map(&:opt_code)).to eq([opcode, opcode])
      expect(pair.map(&:title).uniq).to eq([:"base_type_#{name.to_s.downcase}"])
      expect(pair.map(&:to_s)).to eq(['', ''])
    end
  end

  it 'serializes grouped statement nodes in field order' do
    input = 'id'
    key = nodes::IcBaseTypeKey.new(input, 0...2, [])
    value = nodes::IcBaseTypeValue.new(input, 0...2, [])
    child = nodes::IcBaseTypeChild.new(input, 0...2, [key, value])
    root = nodes::StatementNode.new(input, 0...2, [child])
    writer = IcAgent::Ast::Writer.new(root)
    expect(writer.write(:array)).to eq([:named_node, [:base_type_child, [:base_type_key], [:base_type_value]]])
    expect(writer.write).to eq("NAMED_NODE \n")
  end
end

RSpec.describe 'Signing adapters used by protocol requests' do
  it 'checks external sender binding and keeps the signer out of diagnostics' do
    key = IcAgent::Identity.new
    signer = IcAgent::ExternalIdentity.new(key.der_pubkey) { |bytes| key.sign(bytes).last }
    expect(signer.sender.to_s).to eq(key.sender.to_s)
    expect(signer.inspect).to eq('#<IcAgent::ExternalIdentity>')
    expect(signer.sign('test').last.bytesize).to eq(64)
  end

  it 'accepts disposable hex delegation links and rejects malformed identity material' do
    parent = IcAgent::Identity.new
    leaf = IcAgent::Identity.new
    data = { 'pubkey' => leaf.der_pubkey, 'expiration' => 127 }
    message = "\x1Aic-request-auth-delegation".b + IcAgent::Utils.to_request_id(data)
    link = { 'delegation' => data.merge('pubkey' => leaf.der_pubkey.unpack1('H*')),
             'signature' => parent.sign(message).last.unpack1('H*') }
    chain = JSON.generate('publicKey' => parent.der_pubkey.unpack1('H*'), 'delegations' => [link])
    delegated = IcAgent::DelegateIdentity.from_json(JSON.generate([nil, leaf.privkey]), chain)
    expect(delegated.sender.to_s).to eq(parent.sender.to_s)
    expect { IcAgent::DelegateIdentity.from_json('[null,"bad"]', chain) }.to raise_error(IcAgent::VerificationError)
  end
end
