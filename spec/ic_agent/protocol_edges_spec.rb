# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Protocol response boundaries' do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client, verify_query_signatures: false) }
  let(:args) { ['aaaaa-aa', 'read', '4449444c0000'] }

  it 'retains the original ID on malformed query and read_state responses' do
    allow(agent).to receive(:query_endpoint).and_return(IcAgent::CBOR::Tagged.new(55_799, { 'status' => 'unknown' }))
    expect { agent.query_raw(*args) }.to raise_error(IcAgent::ProtocolError) { |e| expect(e.request_id.size).to eq(32) }
    allow(agent).to receive(:read_state_endpoint).and_return('Invalid path requested.')
    expect { agent.read_state_raw(args.first, []) }.to raise_error(IcAgent::ProtocolError)
  end

  it 'retains the read_state request ID when nested CBOR is truncated' do
    body = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'certificate' => ''.b }))
    allow(agent).to receive(:read_state_endpoint).and_return(body)
    expect { agent.read_state_raw(args.first, []) }.to raise_error(IcAgent::DecodeError) do |error|
      expect(error.request_id.bytesize).to eq(32)
    end
  end

  it 'never polls malformed or unexpected synchronous responses' do
    [['bogus', nil, IcAgent::ProtocolError], ['replied', ''.b, IcAgent::DecodeError]].each do |status, cert, error|
      body = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'status' => status, 'certificate' => cert }))
      expect(client).to receive(:submit).once.and_return(IcAgent::HttpTransport::Response.new(200, {}, body))
      expect { agent.update_raw(*args) }.to raise_error(error) { |e| expect(e.request_id.bytesize).to eq(32) }
    end
  end

  it 'distinguishes unknown write outcomes from query errors' do
    allow(agent).to receive(:submit).and_return(nil)
    allow(agent).to receive(:poll).and_raise(IcAgent::TransportError.new('lost'))
    expect { agent.update_raw(*args) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id.bytesize).to eq(32)
    end
  end

  it 'rejects certified terminal states with no rejection code' do
    allow(agent).to receive(:request_status_raw).and_return(['rejected', IcAgent::CBOR::Tagged.new(55_799, { 'tree' => [0] })])
    expect { agent.wait('aaaaa-aa', 'id') }.to raise_error(IcAgent::ProtocolError)
  end

  it 'handles IC streaming maps without accepting duplicate keys' do
    cbor = IcAgent::CBOR
    expect(cbor.decode(["bf6161f56162f4616320ff"].pack('H*'))).to eq('a' => true, 'b' => false, 'c' => -1)
    expect(cbor.decode(cbor.encode(ok: [true, false]))).to eq('ok' => [true, false])
    expect { cbor.decode(['bf616100616101ff'].pack('H*')) }.to raise_error(cbor::MalformedFormatError)
    expect { cbor.encode(Object.new) }.to raise_error(ArgumentError)
  end
end
