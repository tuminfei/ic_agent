# frozen_string_literal: true

require 'tmpdir'

RSpec.describe IcAgent::FileRecovery do
  around { |example| Dir.mktmpdir { |dir| @dir = dir; example.run } }
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client) }
  let(:actor) { IcAgent::Actor.new(agent, '2vxsx-fae', 'service : { put : (nat) -> (nat) }') }
  let(:args) { { directory: @dir, network: 'local', operation: 'order1', key: 'k' * 32 } }
  let(:store) { described_class.new(**args) }

  def submit
    expect(client).to receive(:submit).once do |_, id, _|
      expect(store.reconcile(actor, :put, &:request_id)).to eq(id)
      IcAgent::HttpTransport::Response.new(202, {}, ''.b)
    end
    actor.submit_update(:put, 7, recovery_store: store)
  end

  it 'identifies cancellation after persistence without submitting' do
    expect(client).not_to receive(:submit)
    options = IcAgent::CallOptions.new(cancelled: -> { File.exist?(File.join(@dir, 'order1.receipt')) })
    expect { actor.submit_update(:put, 7, options: options, recovery_store: store) }
      .to raise_error(IcAgent::TimeoutError) do |error|
        expect(error.phase).to eq(:before_submit)
        expect(error.request_id.bytesize).to eq(32)
      end
    expect(Dir.children(@dir)).to be_empty
  end

  it 'retains the ID if pre-dispatch cleanup fails' do
    expect(client).not_to receive(:submit)
    path = File.join(File.realpath(@dir), 'order1.receipt')
    allow(File).to receive(:unlink).and_call_original
    allow(File).to receive(:unlink).with(path).and_raise(Errno::EACCES)
    options = IcAgent::CallOptions.new(cancelled: -> { File.exist?(path) })
    expect { actor.submit_update(:put, 7, options: options, recovery_store: store) }
      .to raise_error(IcAgent::TimeoutError) do |error|
        expect(error.cause_class).to eq(Errno::EACCES)
        expect(error.phase).to eq(:before_submit)
        expect(error.request_id).to eq(store.reconcile(actor, :put, &:request_id))
      end
  end

  it 'identifies a deadline during storage without submitting' do
    expect(client).not_to receive(:submit)
    slow = Object.new
    slow.define_singleton_method(:persist) { |_, id| @id = id; sleep 2 }
    options = IcAgent::CallOptions.new(timeout: 0.2)
    expect { actor.submit_update(:put, 7, options: options, recovery_store: slow) }
      .to raise_error(IcAgent::TimeoutError) do |error|
        expect(error.phase).to eq(:before_submit)
        expect(error.request_id).to eq(slow.instance_variable_get(:@id))
      end
  end

  it 'persists before dispatch and refuses duplicate submissions' do
    receipt = submit
    expect { actor.submit_update(:put, 7, recovery_store: store) }.to raise_error(IcAgent::AgentError, /already/)
    expect(described_class.new(**args).reconcile(actor, :put, &:request_id)).to eq(receipt.request_id)
  end

  it 'retains a failed transaction and excludes competing readers' do
    submit
    expect do
      store.reconcile(actor, :put, clear: true) { store.reconcile(actor, :put, &:request_id) }
    end.to raise_error(IcAgent::AgentError, /already/)
    expect(store.reconcile(actor, :put, clear: true, &:request_id).size).to eq(32)
    expect { store.reconcile(actor, :put, &:request_id) }.to raise_error(Errno::ENOENT)
  end

  [{ network: 'ic' }, { key: 'z' * 32 }].each_with_index do |changes, i|
    it "rejects mismatched recovery context #{i}" do
      submit
      expect { described_class.new(**args.merge(changes)).reconcile(actor, :put, &:request_id) }
        .to raise_error(IcAgent::VerificationError)
    end
  end

  [{ network: '' }, { operation: '../order' }, { operation: '' }, { key: 'bad' }].each_with_index do |changes, i|
    it "rejects invalid storage configuration #{i}" do
      expect { described_class.new(**args.merge(changes)) }.to raise_error(ArgumentError)
    end
  end
end
