# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Explicit byte calls and query deadlines' do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client, verify_query_signatures: false) }
  let(:id) { 'aaaaa-aa' }

  def tagged(data)
    IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, data))
  end

  def reply(bytes)
    tagged('status' => 'replied', 'reply' => { 'arg' => bytes })
  end

  it 'preserves request and reply bytes while legacy raw still decodes Candid' do
    didl = "DIDL\0\0".b
    [''.b, "\x80\xff".b, didl, 'DIDLbroken'.b].each do |bytes|
      expect(client).to receive(:query).with('2vxsx-fae', anything) do |_, data|
        expect(IcAgent::CBOR.decode(data).dig('content', 'arg')).to eq(bytes)
        reply(bytes)
      end
      result = agent.query_bytes(id, 'echo', bytes, '2vxsx-fae')
      expect(result).to eq(bytes)
      expect(result.encoding).to eq(Encoding::BINARY)
    end
    expect(client).to receive(:query).once.and_return(reply(didl))
    expect(agent.query_raw(id, 'echo', '4449444c0000')).to eq([])
    expect { agent.update_bytes(id, 'echo', 'text') }.to raise_error(ArgumentError)
  end

  [200, 202].each do |status|
    it "returns opaque bytes from a #{status} update with one submission" do
      bytes = "DIDL\xff".b
      allow(agent).to receive(:verify).and_return(true)
      expect(client).to receive(:submit).once do |_, rid, envelope|
        expect(IcAgent::CBOR.decode(envelope).dig('content', 'arg')).to eq(bytes)
        leaves = [1, [2, 'reply'.b, [3, bytes]], [2, 'status'.b, [3, 'replied'.b]]]
        cert = tagged('tree' => [2, 'request_status'.b, [2, rid, leaves]])
        body = tagged('status' => 'replied', 'certificate' => cert)
        if status == 202
          expect(client).to receive(:read_state).once.and_return(body)
          body = ''.b
        end
        IcAgent::HttpTransport::Response.new(status, {}, body)
      end
      expect(agent.update_bytes(id, 'echo', bytes)).to eq(bytes)
    end
  end

  it 'resumes an opaque update without decoding or resubmitting' do
    rid = 'r'.b * 32
    expect(client).not_to receive(:submit)
    allow(agent).to receive(:verify).and_return(true)
    leaves = [1, [2, 'reply'.b, [3, 'DIDL'.b]], [2, 'status'.b, [3, 'replied'.b]]]
    cert = tagged('tree' => [2, 'request_status'.b, [2, rid, leaves]])
    expect(client).to receive(:read_state).once.and_return(tagged('certificate' => cert))
    receipt = agent.resume_update(id, rid, bytes: true)
    2.times { expect(receipt.wait).to eq('DIDL'.b) }
  end

  it 'rejects invalid timeouts before sending' do
    expect(client).not_to receive(:query)
    expect { agent.query_raw(id, 'q', '', timeout: -1) }.to raise_error(ArgumentError)
    expect { agent.query_many([], timeout: Float::NAN) }.to raise_error(ArgumentError)
  end

  it 'keeps unknown outcomes and query rejections distinct' do
    expect(client).to receive(:submit).once.and_raise(IcAgent::TransportError)
    expect { agent.update_bytes(id, 'write', ''.b) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id.size).to eq(32)
    end
    expect(client).to receive(:query).once.and_return(tagged('status' => 'rejected', 'reject_code' => 4, 'reject_message' => 'no'))
    expect { agent.query_bytes(id, 'read', ''.b) }.to raise_error(IcAgent::RejectError)
  end

  it 'cancels queued queries without sending and bounds a blocked adapter' do
    stop = -> { true }
    expect { agent.query_raw(id, 'q', '', cancelled: stop) }.to raise_error(IcAgent::TimeoutError, /cancel/)
    expect(agent.query_many([[id, 'q', '']], cancelled: stop).first.error).to be_a(IcAgent::TimeoutError)
    expect(client).to(receive(:query).once { sleep 3 })
    expect { agent.query_bytes(id, 'q', ''.b, timeout: 0.1) }.to raise_error(IcAgent::TimeoutError)
  end

  it 'propagates the budget and stops before another gateway attempt' do
    transport = instance_double(IcAgent::HttpTransport)
    reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, IcAgent::Client.new(transport: transport, read_retries: 2))
    stop = false
    expect(transport).to receive(:request).once do |_, _, **options|
      expect(options.fetch(:read_timeout)).to be_between(0, 1)
      stop = true
      IcAgent::HttpTransport::Response.new(503, {}, ''.b)
    end
    expect { reader.query_raw(id, 'q', '', timeout: 1, cancelled: -> { stop }) }.to raise_error(IcAgent::TimeoutError)
  end

  it 'never returns a reply if signature verification exceeds the deadline' do
    reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
    body = tagged('status' => 'replied', 'reply' => { 'arg' => 'ok'.b }, 'signatures' => [])
    expect(client).to receive(:query).once.and_return(body)
    expect(reader).to receive(:read_state_raw).once.and_return(:certificate)
    allow_any_instance_of(IcAgent::Certification).to receive(:verify_query!) { sleep 3 }
    expect { reader.query_bytes(id, 'read', ''.b, timeout: 0.1) }.to raise_error(IcAgent::TimeoutError) do |e|
      expect(e.request_id.size).to eq(32)
    end
  end

  it 'preserves receipts and query isolation on a frozen Agent' do
    agent.freeze
    submitted = []
    expect(client).to receive(:submit).once do |_, rid, _|
      submitted << rid
      IcAgent::HttpTransport::Response.new(202, {}, ''.b)
    end
    receipt = agent.submit_update(id, 'write', '')
    expect(submitted).to eq([receipt.request_id])
    expect(agent.resume_update(id, receipt.request_id, bytes: true).request_id).to eq(receipt.request_id)
    expect(client).to receive(:query).twice.and_return(reply("DIDL\0\0".b))
    expect(agent.query_bytes(id, 'get', ''.b, timeout: 1)).to eq("DIDL\0\0".b)
    expect(agent.query_raw(id, 'get', '')).to eq([])
    expect(agent).to be_frozen
  end

  it 'keeps body-only transport adapters usable with a batch deadline' do
    adapter = Object.new
    response = IcAgent::HttpTransport::Response.new(200, {}, reply('ok'.b))
    adapter.define_singleton_method(:request) { |_verb, _path, body:| response if body }
    agent.client = IcAgent::Client.new(transport: adapter)
    item = agent.query_many([[id, 'read', '']], timeout: 1).first
    expect(item.error).to be_nil
    expect(item.value).to eq('ok')
  end

  it 'does not lengthen a persistent transport read timeout to the batch deadline' do
    http = instance_double(Net::HTTP, started?: false, request: instance_double(Net::HTTPResponse, code: '200', each_header: {}, body: reply('ok'.b)))
    pool = IcAgent::PersistentTransport.new('https://example.org', read_timeout: 0.25)
    allow(pool).to receive(:connect).and_return(http)
    expect(http).to receive(:read_timeout=).with(0.25)
    expect(http).to receive(:write_timeout=).with(0.25)
    agent.client = IcAgent::Client.new(transport: pool)
    expect(agent.query_raw(id, 'read', '', timeout: 10)).to eq('ok')
  end
end
