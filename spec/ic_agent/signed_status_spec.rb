# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::SignedStatus do
  let(:route) { 'ryjl3-tyaaa-aaaaa-aaaba-cai' }
  let(:identity) { IcAgent::Identity.new }
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(identity, client) }
  let(:reader) { IcAgent::Agent.new(IcAgent::Identity.anonymous, client) }
  let(:id) { Random.bytes(32) }
  let(:expected) { { canister_id: route, sender: identity.sender.to_str, request_id: id } }
  let(:request) { agent.sign_request_status(route, id) }

  def response(tree)
    tag = ->(hash) { IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, hash)) }
    tag.call('certificate' => tag.call('tree' => tree))
  end

  it 'keeps the original update id separate and rejects mismatches before reading' do
    expect(request.request_id).not_to eq(id)
    expect(request.update_id).to eq(id)
    expect(request.inspect).not_to include(identity.sender.to_str)
    expect(client).not_to receive(:read_state)
    [expected.merge(request_id: Random.bytes(32)), expected.merge(sender: '2vxsx-fae')].each do |bad|
      expect { reader.request_status_signed(request.to_bytes, **bad) }.to raise_error(IcAgent::VerificationError)
    end
    expect { reader.wait_signed(request.to_bytes, **expected, cancelled: -> { true }) }
      .to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id).to eq(id) }
  end

  it 'bounds and sanitizes cancellation callbacks' do
    [-> { sleep 1 }, -> { raise ArgumentError, 'private' }].each do |callback|
      expect { reader.wait_signed(request.to_bytes, **expected, timeout: 0.02, cancelled: callback) }
        .to raise_error(IcAgent::UnknownOutcomeError) { |e|
          expect(e.message).not_to include('private')
          expect(e.request_id).to eq(id)
        }
    end
  end

  it 'sanitizes transport failures' do
    allow(client).to receive(:read_state) { raise 'private' }
    expect { reader.request_status_signed(request.to_bytes, **expected) }.to raise_error(IcAgent::TransportError) { |e|
      expect(e.request_id).to eq(id)
      expect(e.message).not_to include('private')
      expect(e.cause).to be_nil
    }
  end

  it 'distinguishes absent, incomplete and certified terminal paths without a write' do
    allow(reader).to receive(:verify).and_return(true)
    tree = [2, 'request_status'.b, [2, id, [1, [2, 'reply'.b, [3, 'ok'.b]], [2, 'status'.b, [3, 'replied'.b]]]]]
    allow(client).to receive(:read_state).with(route, request.to_bytes)
      .and_return(response([0]), response([4, Random.bytes(32)]), response(tree))
    expect(reader.request_status_signed(request.to_bytes, **expected).first).to be_nil
    expect { reader.wait_signed(request.to_bytes, **expected) }.to raise_error(IcAgent::VerificationError)
    expect(reader.wait_signed(request.to_bytes, **expected)).to eq('ok'.b)
  end

  it 'preserves done and certified rejection outcomes' do
    allow(reader).to receive(:verify).and_return(true)
    path = ->(node) { response([2, 'request_status'.b, [2, id, node]]) }
    done = path.call([2, 'status'.b, [3, 'done'.b]])
    rejected = path.call([1, [2, 'reject_code'.b, [3, "\x04".b]],
                          [1, [2, 'reject_message'.b, [3, 'stopped'.b]], [2, 'status'.b, [3, 'rejected'.b]]]])
    allow(client).to receive(:read_state).and_return(done, rejected)
    expect { reader.wait_signed(request.to_bytes, **expected) }.to raise_error(IcAgent::UnknownOutcomeError, /no longer/)
    expect { reader.wait_signed(request.to_bytes, **expected) }.to raise_error(IcAgent::RejectError) { |e|
      expect(e.source).to eq(:certified)
      expect(e.request_id).to eq(id)
    }
  end

  it 'rejects unverifiable evidence and bounds waits' do
    allow(client).to receive(:read_state).and_return(response([0]))
    expect { reader.wait_signed(request.to_bytes, **expected) }.to raise_error(IcAgent::VerificationError)
    allow(client).to receive(:read_state) { sleep 1 }
    expect { reader.wait_signed(request.to_bytes, **expected, timeout: 0.02) }
      .to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id).to eq(id) }
  end

  it 'checks cancellation again after pool checkout and before sending' do
    cancelled = false
    observer = ->(event) { cancelled = true if event[:phase] == :connect }
    pool = IcAgent::PersistentTransport.new('https://example.test', observer: observer)
    http = double('http', started?: true, finish: nil, :read_timeout= => nil, :write_timeout= => nil)
    allow(pool).to receive(:connect).and_return(http)
    expect(http).not_to receive(:request)
    reader.client = IcAgent::Client.new(transport: pool)
    expect { reader.wait_signed(request.to_bytes, **expected, cancelled: -> { cancelled }) }
      .to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id).to eq(id) }
  ensure
    pool&.close
  end

  it 'distinguishes pruned terminal evidence from proven missing fields' do
    allow(reader).to receive(:verify).and_return(true)
    %w[replied rejected].each do |status|
      leaf = [2, 'status'.b, [3, status.b]]
      tree = ->(node) { response([2, 'request_status'.b, [2, id, node]]) }
      allow(client).to receive(:read_state).and_return(tree.call([1, [4, Random.bytes(32)], leaf]), tree.call(leaf))
      expect { reader.wait_signed(request.to_bytes, **expected) }
        .to raise_error(IcAgent::VerificationError) { |e| expect(e.request_id).to eq(id) }
      expect { reader.wait_signed(request.to_bytes, **expected) }.to raise_error(IcAgent::ProtocolError)
    end
  end
end
