# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe IcAgent::SignedUpdate do
  let(:id) { 'ryjl3-tyaaa-aaaaa-aaaba-cai' }
  let(:identity) { IcAgent::Identity.new }
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(identity, client) }
  let(:receiver) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client) }
  let(:signed) { agent.sign_update(id, 'increment', 'abc'.b) }
  let(:opts) do
    { canister_id: id, sender: identity.sender.to_str, method_name: 'increment',
      request_id: signed.request_id, argument_hash: Digest::SHA256.digest('abc') }
  end
  around do |example|
    Dir.mktmpdir do |dir|
      @path = File.join(dir, 'record')
      example.run
    end
  end

  def dispatch(expected = opts)
    receiver.submit_signed_update(signed.to_bytes, checkpoint: @path, **expected)
  end

  it 'rejects mismatches before reserving a file or sending' do
    expect(client).not_to receive(:submit)
    expect { dispatch(opts.merge(timeout: -1)) }.to raise_error(ArgumentError)
    opts.each_key do |key|
      expect { dispatch(opts.merge(key => 'changed')) }.to raise_error(IcAgent::VerificationError)
    end
    expect { receiver.inspect_signed_query(signed.to_bytes, **opts) }.to raise_error(IcAgent::VerificationError)
    expect(File.exist?(@path)).to be(false)
  end

  it 'records the original ID and refuses to retry after response loss' do
    expect(client).to receive(:submit).once do
      expect(receiver.signed_status_options(@path)).to include(opts.slice(:canister_id, :sender, :request_id))
      raise IOError
    end
    expect { dispatch }.to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id).to eq(signed.request_id) }
    expect { dispatch }.to raise_error(IcAgent::AgentError, /reserved/)
    recovery = receiver.signed_status_options(@path)
    read = agent.sign_request_status(id, signed.request_id)
    receiver.root_key = 'changed'.b
    expect { receiver.wait_signed(read.to_bytes, **recovery) }.to raise_error(IcAgent::VerificationError)
    expect { receiver.signed_status_options(@path) }.to raise_error(IcAgent::VerificationError)
  end

  it 'reserves one send under concurrent submission and treats 202 as pending' do
    signed
    opts
    expect(client).to receive(:submit).once.and_return(IcAgent::HttpTransport::Response.new(202, {}, ''.b))
    results = 4.times.map do
      Thread.new do
        dispatch.reply
      rescue IcAgent::AgentError => e
        raise unless e.message.include?('reserved')

        :duplicate
      end
    end.map(&:value)
    expect(results).to contain_exactly(nil, :duplicate, :duplicate, :duplicate)
  end

  it 'does not expose a relay error containing the envelope' do
    allow(client).to receive(:submit) { raise IcAgent::VerificationError, 'private' }
    expect { dispatch }.to raise_error(IcAgent::UnknownOutcomeError) { |e|
      expect(e.message).not_to include('private')
      expect(e.cause).to be_nil
    }
  end

  it 'does not accept an uncertified 200' do
    allow(client).to receive(:submit).and_return(IcAgent::HttpTransport::Response.new(200, {}, ''.b))
    expect { dispatch }.to raise_error(IcAgent::Error) { |e| expect(e.request_id).to eq(signed.request_id) }
  end

  it 'reads the same home-relative checkpoint used at submission' do
    allow(File).to receive(:expand_path).and_call_original
    allow(File).to receive(:expand_path).with('~/pending').and_return(@path)
    allow(client).to receive(:submit).and_return(IcAgent::HttpTransport::Response.new(202, {}, ''.b))
    receiver.submit_signed_update(signed.to_bytes, checkpoint: '~/pending', **opts)
    expect(receiver.signed_status_options('~/pending')).to include(opts.slice(:canister_id, :sender, :request_id))
  end

  it 'does not report an unsent ID as the checkpoint to reconcile' do
    expect(client).to receive(:submit).once.and_return(IcAgent::HttpTransport::Response.new(202, {}, ''.b))
    dispatch
    other = agent.sign_update(id, 'increment', 'abc'.b)
    expect { receiver.submit_signed_update(other.to_bytes, checkpoint: @path, **opts.merge(request_id: other.request_id)) }
      .to raise_error(IcAgent::AgentError, /reserved/) { |e| expect(e.request_id).to be_nil }
    expect(receiver.signed_status_options(@path).fetch(:request_id)).to eq(signed.request_id)
  end

  it 'rejects invalid routes, senders and trailing data in recovery records' do
    allow(client).to receive(:submit).and_return(IcAgent::HttpTransport::Response.new(202, {}, ''.b))
    dispatch
    data = File.binread(@path)
    row = JSON.parse(data)
    [row.merge('sender' => '2vxsx-fae').to_json, row.merge('canister_id' => 'aaaaa-aa').to_json,
     data.ljust(4096) + 'extra'].each do |broken|
      File.binwrite(@path, broken)
      expect { receiver.signed_status_options(@path) }.to raise_error(IcAgent::VerificationError)
    end
  end
end
