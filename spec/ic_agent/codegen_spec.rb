# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe IcAgent::Codegen do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @path = File.join(dir, 'input.did')
      example.run
    end
  end

  def generate(source, name, check: false)
    File.write(@path, source)
    described_class.generate(@path, name: name, output: @dir, check: check)
  end

  def client(name)
    scope = Module.new
    scope.module_eval(File.read(File.join(@dir, "#{name.downcase}.rb")))
    scope.const_get(name)
  end

  it 'types the recovery store on generic and method-specific submissions' do
    generate('service : { put : () -> () }', 'Demo')
    lines = File.readlines(File.join(@dir, 'demo.rbs')).grep(/def submit_/)
    expect(lines.size).to eq(2)
    expect(lines).to all(include('?recovery_store: ::IcAgent::_RecoveryStore?'))
  end

  it 'preserves the explicit query helper when the service defines query_async' do
    generate('service : { query_async : () -> (nat) query; put : () -> () }', 'Demo')
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, instance_double(IcAgent::Client))
    agent.define_singleton_method(:invoke_candid) { |*_, **_| [{ 'value' => 42 }] }
    actor = client('Demo').new(agent, '2vxsx-fae')
    pool = IcAgent::QueryPool.new
    expect(actor.query_async(:query_async, pool: pool).value).to eq([42])
    expect(actor.invoke('query_async')).to eq([42])
    expect { actor.query_async(:put, pool: pool) }.to raise_error(ArgumentError)
  ensure
    pool&.close
  end

  it 'restores the signed ID even when a query is named restore_update' do
    generate('service : { restore_update : () -> (nat) query; put : () -> () }', 'Demo')
    transport = instance_double(IcAgent::Client)
    expect(transport).to receive(:submit).once.and_return(IcAgent::HttpTransport::Response.new(202, {}, ''.b))
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, transport)
    agent.define_singleton_method(:invoke_candid) { |*_, **_| [{ 'value' => 42 }] }
    actor = client('Demo').new(agent, '2vxsx-fae')
    expect(actor.invoke('restore_update')).to eq([42])
    key = 'k'.b * 32
    receipt = actor.submit_update(:put)
    record = receipt.recovery_record(key: key)
    expect(actor.restore_update(:put, record: record, key: key).request_id).to eq(receipt.request_id)
  end

  it 'generates deterministic bindings and detects drift without writing' do
    source = 'service : { get : (nat) -> (text) query }'
    expect(generate(source, 'Demo', check: true)).to be(false)
    expect(generate(source, 'Demo')).to be(true)
    expect(generate(source, 'Demo', check: true)).to be(true)
    expect(generate(source.sub('nat', 'text'), 'Demo', check: true)).to be(false)
    expect(File.read(File.join(@dir, 'demo.rbs'))).to include('def get: (Integer) -> [String]')
  end

  it 'keeps conflicting signatures isolated and delegates to the same dynamic wire path' do
    id = '2vxsx-fae'
    agent = instance_double(IcAgent::Agent)
    calls = []
    allow(agent).to receive(:query_raw) do |target, name, hex, _, route|
      calls << [target, name, hex, route]
      [{ 'value' => 'ok' }]
    end
    [['First', 'nat', 9], ['Second', 'text', 'nine']].each do |name, type, value|
      source = "service : { read : (#{type}) -> (text) query }"
      generate(source, name)
      expect(client(name).new(agent, id).read(value)).to eq(IcAgent::Actor.new(agent, id, source).read(value))
      expect(calls[-1]).to eq(calls[-2])
    end
    expect(calls.first).not_to eq(calls.last)
  end

  it 'passes a fresh cancellation check through a generated client' do
    generate('service : { read : () -> (nat) query }', 'Bounded')
    transport = instance_double(IcAgent::Client)
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, transport)
    expect(transport).not_to receive(:query)
    options = IcAgent::CallOptions.new(cancelled: -> { true })
    expect { client('Bounded').new(agent, 'aaaaa-aa', options: options).read }.to raise_error(IcAgent::TimeoutError)
  end

  it 'handles recursion and reserved names through invoke' do
    source = 'type List = opt record { value : nat; next : List }; service : { go : (List) -> (); "class" : () -> () query }'
    generate(source, 'Recursive')
    agent = instance_double(IcAgent::Agent)
    obj = client('Recursive').new(agent, 'aaaaa-aa')
    expect(agent).to receive(:query_raw).with('aaaaa-aa', 'class', '4449444c0000', [], 'aaaaa-aa').and_return([])
    expect(obj.invoke('class')).to eq([])
    expect(obj.class.name).to end_with('Recursive')
    expect(agent).to receive(:update_raw).and_return([])
    expect(obj.go([])).to eq([])
  end

  it 'validates both output destinations before replacing either file' do
    source = 'service : { get : () -> (nat) query }'
    generate(source, 'Demo')
    ruby = File.join(@dir, 'demo.rb')
    before = File.binread(ruby)
    File.unlink(ruby + 's')
    Dir.mkdir(ruby + 's')
    expect { generate(source.sub('nat', 'text'), 'Demo') }.to raise_error(ArgumentError)
    expect(File.binread(ruby)).to eq(before)
    Dir.rmdir(ruby + 's')
    File.write(ruby + 's', 'class Existing; end')
    expect { generate(source, 'Demo') }.to raise_error(ArgumentError)
    expect(File.read(ruby + 's')).to eq('class Existing; end')
  end

  it 'protects bindings with a different class but the same output stem' do
    source = 'service : {}'
    generate(source, 'FooBar')
    expect { generate(source, 'Foo_Bar') }.to raise_error(ArgumentError)
    expect(generate(source, 'FooBar', check: true)).to be(true)
    expect(generate(source, 'FooBar')).to be(true)
  end

  it 'rejects constant injection, malformed DID, and output symlinks' do
    expect { generate('service : {}', '../Oops') }.to raise_error(ArgumentError)
    expect { generate('service : {}', 'Object') }.to raise_error(ArgumentError)
    expect { generate('invalid', 'Demo') }.to raise_error(IcAgent::ValueError)
    original = File.join(@dir, 'demo.rb')
    File.write(original, 'service : {}')
    expect { described_class.generate(original, name: 'Demo', output: @dir) }.to raise_error(ArgumentError)
    expect(File.read(original)).to eq('service : {}')
    File.unlink(original)
    File.symlink(@path, File.join(@dir, 'demo.rb'))
    expect { generate('service : {}', 'Demo') }.to raise_error(ArgumentError)
  end

  it 'never interprets an old same-name query argument as an update method' do
    source = 'service : { submit_update : (text) -> (nat) query; delete : () -> () }'
    generate(source, 'Demo')
    transport = instance_double(IcAgent::Client)
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, transport, verify_query_signatures: false)
    id = 'ryjl3-tyaaa-aaaaa-aaaba-cai'
    expect(transport).not_to receive(:submit)
    generated = client('Demo').new(agent, id)
    expect(generated).not_to respond_to(:submit_delete)
    expect(File.read(File.join(@dir, 'demo.rbs'))).not_to include('def submit_delete:')
    [IcAgent::Actor.new(agent, id, source), generated].each do |actor|
      expect { actor.submit_update('delete') }.to raise_error(ArgumentError, /invoke/)
    end
  end
end
