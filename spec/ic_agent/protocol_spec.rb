# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'IC synchronous calls' do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client) }
  let(:args) { ['aaaaa-aa', 'test', '4449444c0000'] }

  def tagged(value)
    IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, value))
  end

  def response(status, body)
    IcAgent::HttpTransport::Response.new(status, {}, body)
  end

  def certificate(id, status)
    fields = { 'status' => status, 'reply' => 'ok', 'reject_message' => 'denied', 'reject_code' => "\x04".b }
    leaves = fields.map { |name, value| [2, name.b, [3, value.b]] }.reduce { |a, b| [1, a, b] }
    tagged('tree' => [2, 'request_status'.b, [2, id, leaves]])
  end

  def synchronous(status)
    expect(client).to receive(:submit).once do |_, id, _|
      response(200, tagged('status' => 'replied', 'certificate' => certificate(id, status)))
    end
  end

  it 'bounds synchronous verification and never replays a slow reply' do
    synchronous('replied')
    expect(agent).to receive(:verify).once do
      sleep 5
      true
    end
    expect { agent.update_raw(*args, timeout: 1) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id.bytesize).to eq(32)
      expect(e.cause_class).to eq(IcAgent::TimeoutError)
    end
  end

  it 'keeps malformed rejection evidence distinct from business rejection' do
    [{}, { 'reject_code' => '2', 'reject_message' => 'busy' },
     { 'reject_code' => 2, 'reject_message' => nil }].each do |fields|
      body = tagged(fields.merge('status' => 'non_replicated_rejection'))
      expect(client).to receive(:submit).once.and_return(response(200, body))
      expect { agent.update_raw(*args) }.to raise_error(IcAgent::ProtocolError) do |error|
        expect(error.request_id.bytesize).to eq(32)
      end
    end
  end

  it 'resumes unknown reads through a deadline after disconnect and never resubmits' do
    original = nil
    expect(client).to receive(:submit).once do |_, id, _|
      original = id
      raise IcAgent::TransportError
    end
    expect { agent.update_raw(*args) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id).to eq(original)
    end
    clock = 0
    allow(agent).to receive(:monotonic) { clock }
    allow(agent).to receive(:sleep) { |delay| clock += delay }
    states = %w[unknown unknown replied]
    expect(client).to receive(:read_state).exactly(3).times do |_, envelope|
      path = IcAgent::CBOR.decode(envelope)['content']['paths'].first
      expect(path).to eq(['request_status'.b, original])
      tagged('certificate' => certificate(original, states.shift))
    end
    expect(agent).to receive(:verify).exactly(3).times.and_return(true)
    expect(agent.wait(args.first, original, delay: 1, timeout: 2)).to eq(['unknown', nil])
    expect(agent.wait(args.first, original)).to eq(['replied', 'ok'])
  end

  it 'checks the certificate before returning a synchronous result' do
    synchronous('replied')
    expect(agent).to receive(:verify).once.and_return(true)
    expect(agent.update_raw(*args)).to eq('ok')
  end

  it 'returns a verified receipt for HTTP 200 and reuses the terminal reply' do
    synchronous('replied')
    expect(agent).to receive(:verify).once.and_return(true)
    expect(client).not_to receive(:read_state)
    receipt = agent.submit_update(*args)
    expect(receipt.wait.replace('changed')).to eq('changed')
    expect(receipt.wait).to eq('ok')
  end

  it 'isolates certified rejection messages across receipt waits' do
    synchronous('rejected')
    expect(agent).to receive(:verify).once.and_return(true)
    receipt = agent.submit_update(*args)
    2.times do
      expect { receipt.wait }.to raise_error(IcAgent::RejectError) do |e|
        expect(e.reject_message).to eq('denied')
        e.reject_message.replace('changed')
      end
    end
  end

  it 'uses certified rejection evidence inside an HTTP success' do
    synchronous('rejected')
    expect(agent).to receive(:verify).once.and_return(true)
    expect { agent.update_raw(*args) }.to raise_error(IcAgent::RejectError) do |e|
      expect([e.source, e.reject_code, e.reject_message]).to eq([:certified, 4, 'denied'])
    end
  end

  it 'never retries or returns a reply if verification fails' do
    synchronous('replied')
    expect(agent).to receive(:verify).once.and_return(false)
    expect { agent.update_raw(*args) }.to raise_error(IcAgent::VerificationError)
  end

  it 'separates a non-replicated rejection from a certified rejection' do
    body = tagged('status' => 'non_replicated_rejection', 'reject_code' => 2, 'reject_message' => 'busy')
    expect(client).to receive(:submit).once.and_return(response(200, body))
    expect { agent.update_raw(*args) }.to raise_error(IcAgent::RejectError) do |e|
      expect([e.source, e.reject_code]).to eq([:non_replicated, 2])
    end
  end

  it 'submits once and polls the same ID after 202' do
    original = nil
    expect(client).to receive(:submit).once do |_, id, _|
      original = id
      response(202, ''.b)
    end
    states = %w[received processing replied]
    expect(client).to receive(:read_state).exactly(3).times do |_, envelope|
      path = IcAgent::CBOR.decode(envelope)['content']['paths'].first
      expect(path).to eq(['request_status'.b, original])
      tagged('certificate' => certificate(original, states.shift))
    end
    expect(agent).to receive(:verify).exactly(3).times.and_return(true)
    expect(agent.update_raw(*args, delay: 0.001)).to eq('ok')
  end

  it 'rejects illegal subnet operations before any transport' do
    subnet = IcAgent::Subnet.new('2vxsx-fae')
    expect(IcAgent::Route.endpoint(subnet, :read_state)).to eq('/api/v3/subnet/2vxsx-fae/read_state')
    expect(IcAgent::Route.endpoint(subnet, :call)).to eq('/api/v4/subnet/2vxsx-fae/call')
    expect { agent.update_raw(*args, nil, subnet) }.to raise_error(IcAgent::ProtocolError)
    expect { agent.query_raw(*args, nil, subnet) }.to raise_error(IcAgent::ProtocolError)
  end
end

RSpec.describe 'Protocol error boundaries' do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client) }
  let(:target) { '2vxsx-fae' }
  let(:id) { 'i'.b * 32 }

  def tagged(value)
    IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, value))
  end

  it 'fails closed for missing signatures, bad proofs and invalid verification settings' do
    expect { IcAgent::Agent.new(nil, client, verify_query_signatures: nil) }.to raise_error(ArgumentError)
    allow(client).to receive(:query).and_return(tagged({}), tagged('signatures' => []), IcAgent::CBOR.encode({}))
    expect { agent.query_raw(target, 'read', '') }.to raise_error(IcAgent::VerificationError, /Missing/)
    expect(agent).to receive(:read_state_raw).once.and_return(nil)
    expect { agent.query_raw(target, 'read', '') }.to raise_error(IcAgent::VerificationError)
    expect { agent.query_raw(target, 'read', '') }.to raise_error(IcAgent::ProtocolError)
  end

  it 'retains the request id when submission disconnects and lets the caller resume' do
    expect(client).to receive(:submit).once.and_raise(IcAgent::TransportError)
    expect { agent.submit(target, id, '') }.to raise_error(IcAgent::UnknownOutcomeError) do |error|
      expect(error.request_id).to eq(id)
    end
    expect(agent).to receive(:request_status_raw).with(target, id).and_return(['done', nil], ['invalid', nil])
    expect(agent.wait(target, id)).to eq(['done', nil])
    expect { agent.wait(target, id) }.to raise_error(IcAgent::ProtocolError)
  end

  it 'rejects invalid DER, invalid credentials and incomplete hash tree paths' do
    expect { agent.extract_der('invalid') }.to raise_error(IcAgent::VerificationError)
    expect { agent.verify(nil, target) }.to raise_error(IcAgent::VerificationError)
    expect { IcAgent::Identity.from_pem('invalid') }.to raise_error(ArgumentError)
    expect { IcAgent::Identity.new('invalid') }.to raise_error(ArgumentError)
    expect { IcAgent::Request.sign_request({ 'sender' => 'other' }, IcAgent::Identity.anonymous) }
      .to raise_error(IcAgent::VerificationError)
    root = IcAgent::Certificate.reconstruct([0])
    expect(root.bytesize).to eq(32)
    expect(IcAgent::Certificate.reconstruct([4, root])).to eq(root)
    expect(IcAgent::Certificate.flatten_forks([0])).to be_empty
  end

  it 'checks nested request arrays, integer labels and unsupported fields' do
    sha = Digest::SHA256
    expect(IcAgent::Utils.encode_list([1, ['a']])).to eq(sha.digest("\x01") + sha.digest(sha.digest('a')))
    expect { IcAgent::Utils.to_request_id('payload' => nil) }.to raise_error(IcAgent::ValueError)
  end
end

RSpec.describe 'Update deadlines' do
  it 'interrupts a blocked submission and a blocked status read without replay' do
    client = instance_double(IcAgent::Client)
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    original = nil
    expect(client).to receive(:submit).once do |_, id, _|
      original = id
      sleep 5
    end
    expect { agent.update_raw('aaaaa-aa', 'write', '4449444c0000', timeout: 1) }
      .to raise_error(IcAgent::UnknownOutcomeError) { |error| expect(error.request_id).to eq(original) }
    expect(agent).to(receive(:request_status_raw).with('aaaaa-aa', original).once { sleep 5 })
    expect { agent.wait('aaaaa-aa', original, timeout: 1) }
      .to raise_error(IcAgent::UnknownOutcomeError) { |error| expect(error.request_id).to eq(original) }
  end
end
