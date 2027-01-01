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
