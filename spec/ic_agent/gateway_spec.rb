# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/certified_sender'

RSpec.describe IcAgent::HttpGateway do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, nil, nil, 240, CertifiedSender.root) }
  let(:gateway) { described_class.new(agent, canister_id: '2vxsx-fae') }
  let(:profile) { 'v2' }
  let(:token) { { 'key' => '/hello', 'content_encoding' => 'identity', 'sha256' => [], 'index' => 1 } }
  let(:callback) { ['2vxsx-fae', 'http_request_streaming_callback'] }
  let(:headers) do
    v = JSON.parse(File.read(File.join(__dir__, "../../test/interop/http_#{profile}.json")))
    cert = CertifiedSender.certificate("\x04".b, [v.fetch('root')].pack('H*'), Time.now.to_i * 10**9)
    proof = "certificate=:#{Base64.strict_encode64(cert)}:, tree=:#{v.fetch('tree')}:, expr_path=:#{v.fetch('path')}:, version=2"
    [['IC-Certificate', proof], ['IC-CertificateExpression', v.fetch('expression')], ['Content-Type', 'text/plain']]
  end

  def stream(upgrade: false, repeat: false, last: 'lo')
    first = { 'status_code' => 200, 'headers' => headers, 'body' => 'hel'.b, 'upgrade' => [upgrade],
              'streaming_strategy' => [{ 'Callback' => { 'callback' => callback, 'token' => token } }] }
    reader = gateway.instance_variable_get(:@reader)
    chunks = [[:response, first], [:chunk, { 'body' => last.b, 'token' => repeat ? [token] : [] }]]
    allow(reader).to receive(:query_bytes) do |id, name, _, timeout:|
      expect(id).to eq('2vxsx-fae')
      expect(timeout).to be_positive
      kind, value = chunks.shift
      expect(name).to eq(kind == :response ? 'http_request' : 'http_request_streaming_callback')
      IcAgent::Candid.encode_bytes([{ type: gateway.instance_variable_get("@#{kind}"), value: value }])
    end
  end

  it 'reassembles and authenticates the complete response before exposing bytes' do
    stream
    expect(gateway.get('/hello').body).to eq('hello')
  end

  %w[exact fallback].each do |name|
    context name do
      let(:profile) { name }
      it 'binds the query and media type to the Rust witness' do
        stream
        expect(gateway.get('/hello?lang=en', accept: 'text/plain').status).to eq(200)
      end

      it 'rejects a different language' do
        stream
        expect { gateway.get('/hello?lang=fr', accept: 'text/plain') }.to raise_error(IcAgent::VerificationError)
      end
    end
  end

  it 'rejects another callback target' do
    callback[0] = 'aaaaa-aa'
    stream
    expect { gateway.get('/hello') }.to raise_error(IcAgent::ProtocolError)
  end

  it 'rejects token loops' do
    stream(repeat: true)
    expect { gateway.get('/hello') }.to raise_error(IcAgent::ProtocolError)
  end

  it 'never upgrades a query' do
    stream(upgrade: true)
    expect { gateway.get('/hello') }.to raise_error(IcAgent::ProtocolError)
  end

  it 'does not return a partial body' do
    stream(last: 'bad')
    expect { gateway.get('/hello') }.to raise_error(IcAgent::VerificationError)
  end

  [{ max_bytes: 2 }, { max_bytes: 4 }, { max_calls: 1 }].each do |opts|
    it "enforces #{opts}" do
      stream
      expect { gateway.get('/hello', **opts) }.to raise_error(IcAgent::ProtocolError)
    end
  end

  [{ timeout: 0 }, { max_calls: -1 }, { max_bytes: 0 }, { accept: "a/b\r" }].each do |opts|
    it "rejects #{opts}" do
      expect { gateway.get('/hello', **opts) }.to raise_error(ArgumentError)
    end
  end
end
