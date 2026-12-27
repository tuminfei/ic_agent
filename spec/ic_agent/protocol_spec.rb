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

  it 'checks the certificate before returning a synchronous result' do
    synchronous('replied')
    expect(agent).to receive(:verify).once.and_return(true)
    expect(agent.update_raw(*args)).to eq('ok')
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
