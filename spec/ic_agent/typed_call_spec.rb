# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Typed binary calls' do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client, verify_query_signatures: false) }
  let(:id) { 'aaaaa-aa' }
  let(:actor) { IcAgent::Actor.new(agent, id, 'service : { echo : (text) -> (text) query; save : (text) -> (); }') }

  it 'matches legacy request IDs and decodes typed replies without hex' do
    allow(agent).to receive(:get_expiry_date).and_return(123)
    ['', '測試', 'a' * 1024, 'b' * 65_536, 'c' * 1_048_576].each do |text|
      type = IcAgent::Candid::BaseTypes.text
      hex = IcAgent::Candid.encode([{ type: type, value: text }])
      ids = []
      expect(client).to receive(:query).twice do |_, envelope|
        content = IcAgent::CBOR.decode(envelope).fetch('content')
        expect(content.fetch('arg')).to eq([hex].pack('H*'))
        ids << IcAgent::Utils.to_request_id(content)
        IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, {
          'status' => 'replied', 'reply' => { 'arg' => content.fetch('arg') }
        }))
      end
      agent.query_raw(id, 'echo', hex, [type])
      expect(actor.echo(text)).to eq([text])
      expect(ids.uniq.size).to eq(1)
    end
  end

  it 'shares only immutable empty arguments and keeps public encoder output independent' do
    empty = IcAgent::Actor.new(agent, id, 'service : { ping : () -> () query }')
    seen = []
    allow(agent).to receive(:invoke_candid) do |_, _, _, bytes, *_|
      seen << bytes
      []
    end
    2.times { empty.ping }
    expect(seen.first).to equal(seen.last)
    expect(seen.first).to be_frozen
    expect(seen.first).to eq(IcAgent::Candid.encode_bytes([]))
    expect(seen.first).not_to equal(IcAgent::Candid.encode_bytes([]))
  end

  it 'never replays a lost submission' do
    expect(client).to receive(:submit).once.and_raise(IcAgent::TransportError, 'lost')
    expect { actor.save('x') }.to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id.size).to eq(32) }
  end

  it 'keeps legacy positional overrides' do
    expect(agent).to receive(:query_raw).with(id, 'echo', /\A4449444c/, anything, id).and_return([])
    expect(actor.echo('x')).to eq([])
  end
end

RSpec.describe IcAgent::CallOptions do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client) }
  let(:id) { 'aaaaa-aa' }
  let(:did) { 'service : { save : (record { timeout : nat }) -> (); }' }

  it 'keeps record fields and stops before submission' do
    expect(client).not_to receive(:submit)
    [described_class.new(timeout: 0), described_class.new(cancelled: -> { true })].each do |options|
      actor = IcAgent::Actor.new(agent, id, did, options: options)
      expect { actor.save('timeout' => 42) }.to raise_error(IcAgent::TimeoutError)
    end
  end

  it 'rejects non-finite budgets and unsupported adapters before dispatch' do
    expect { described_class.new(timeout: Float::NAN) }.to raise_error(ArgumentError)
    actor = IcAgent::Actor.new(Object.new, id, did, options: described_class.new)
    expect { actor.save('timeout' => 5) }.to raise_error(ArgumentError)
  end

  it 'validates options before attempting DID discovery' do
    expect(client).not_to receive(:query)
    expect { IcAgent::Actor.new(agent, id, options: {}) }.to raise_error(ArgumentError, /CallOptions/)
    expect { IcAgent::Interface.new('ICRC-1', options: false) }.to raise_error(ArgumentError, /CallOptions/)
  end

  it 'applies Interface budgets before network access' do
    expect(client).not_to receive(:query)
    interface = IcAgent::Interface.new('ICRC-1', options: described_class.new(timeout: 0))
    expect { interface.invoke(agent, id, 'icrc1_fee') }.to raise_error(IcAgent::TimeoutError)
  end

  it 'keeps response blocks on custom transports separate from pre-send checks' do
    [false, true].each do |routed|
      accepted = nil
      adapter = Object.new
      adapter.define_singleton_method(:request) do |_, _, body:, &on_response|
        accepted = IcAgent::Utils.to_request_id(IcAgent::CBOR.decode(body).fetch('content'))
        response = IcAgent::HttpTransport::Response.new(202, {}, ''.b)
        on_response&.call(response)
        response
      end
      transport = routed ? IcAgent::RouteProvider.new(['https://example.invalid']) { adapter } : adapter
      reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new(transport: transport))
      options = described_class.new(cancelled: -> { !accepted.nil? })
      actor = IcAgent::Actor.new(reader, id, did, options: options)
      expect { actor.save('timeout' => 2) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
        expect(e.request_id).to eq(accepted)
      end
    end
  end

  it 'retains the accepted ID and redacts a failing cancellation check' do
    rid = nil
    options = described_class.new(cancelled: -> { raise IOError, 'private detail' if rid })
    expect(client).to receive(:submit).once do |_, request, _|
      rid = request
      IcAgent::HttpTransport::Response.new(202, {}, ''.b)
    end
    actor = IcAgent::Actor.new(agent, id, did, options: options)
    expect { actor.save('timeout' => 1) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id).to eq(rid)
      expect(e.cause_class).to eq(IOError)
      expect(e.cause).to be_nil
      expect(e.message).not_to include('private detail')
      expect(agent.resume_update(id, e.request_id).request_id).to eq(rid)
    end
  end

  it 'preserves the original ID when cancelled after an accepted update' do
    rid = nil
    options = described_class.new(cancelled: -> { !rid.nil? })
    expect(client).to receive(:submit).once do |_, request, _|
      rid = request
      IcAgent::HttpTransport::Response.new(202, {}, ''.b)
    end
    actor = IcAgent::Actor.new(agent, id, did, options: options)
    expect { actor.save('timeout' => 1) }.to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id).to eq(rid) }
  end
end
