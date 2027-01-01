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

RSpec.describe 'Static site identity profile' do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, nil, nil, 240, CertifiedSender.root) }
  let(:site) { IcAgent::HttpGateway.new(agent, canister_id: '2vxsx-fae') }
  let(:vectors) { JSON.parse(File.read(File.expand_path('../../test/interop/site.json', __dir__))) }

  def serve(*indices)
    allow(site.instance_variable_get(:@reader)).to receive(:query_bytes) do |_, method, _, timeout:|
      expect(method).to eq('http_request')
      expect(timeout).to be_positive
      v = vectors.fetch(indices.shift)
      cert = CertifiedSender.certificate("\x04".b, [v.fetch('root')].pack('H*'), Time.now.to_i * 10**9)
      proof = "version=2, certificate=:#{Base64.strict_encode64(cert)}:, tree=:#{v.fetch('tree')}:, expr_path=:#{v.fetch('path')}:"
      headers = v.fetch('headers').merge('ic-certificate' => proof)
      reply = { 'status_code' => v.fetch('status'), 'body' => v.fetch('body').b,
                'headers' => headers.to_a, 'streaming_strategy' => [], 'upgrade' => [] }
      IcAgent::Candid.encode_bytes([{ type: site.instance_variable_get(:@response), value: reply }])
    end
  end

  it 'writes only the verified aggregate' do
    serve(1, 2)
    io = StringIO.new
    expect(site.download_to('/docs/', io: io)).to eq(5)
    expect(io.string).to eq('hello')
  end

  it 'writes nothing if the final range fails' do
    vectors[2]['body'] = 'xx'
    serve(1, 2)
    io = StringIO.new
    expect { site.download_to('/docs/', io: io) }.to raise_error(IcAgent::VerificationError)
    expect(io.string).to be_empty
  end

  [[0], [1, 2]].each do |order|
    it "delivers certified data from temporary storage #{order}" do
      serve(*order.dup)
      out = StringIO.new(''.b)
      expect(site.download_to(order == [0] ? '/' : '/docs/', io: out, storage: :tempfile)).to eq(5)
      expect(out.string).to eq('hello')
    end
  end

  [[1, 1], [2], [1, 0]].each do |order|
    it "keeps temporary output private on invalid sequence #{order}" do
      serve(*order.dup)
      out = StringIO.new(''.b)
      expect { site.download_to('/docs/', io: out, storage: :tempfile) }.to raise_error(IcAgent::VerificationError)
      expect(out.string).to be_empty
    end
  end

  %w[HELLO tiny longer].each do |corruption|
    it "rejects damaged staging data (#{corruption}) before delivery" do
      serve(0, 0)
      allow(site).to receive(:verify_staging).and_wrap_original do |original, file, *args|
        file.rewind
        file.write(corruption)
        file.truncate(corruption.size)
        original.call(file, *args)
      end
      out = StringIO.new(''.b)
      expect { site.download_to('/', io: out, storage: :tempfile) }.to raise_error(IcAgent::VerificationError)
      expect(out.string).to be_empty
      Dir.mktmpdir do |dir|
        target = File.join(dir, 'site')
        File.write(target, 'original')
        expect { site.download_file('/', destination: target, overwrite: true) }.to raise_error(IcAgent::VerificationError)
        expect(File.read(target)).to eq('original')
      end
    end
  end

  it 'publishes only a complete file and requires explicit overwrite' do
    Dir.mktmpdir do |dir|
      target = File.join(dir, 'page')
      serve(0, 0, 0)
      expect(site.download_file('/', destination: target)).to eq(5)
      File.write(target, 'existing')
      expect { site.download_file('/', destination: target) }.to raise_error(Errno::EEXIST)
      expect(File.read(target)).to eq('existing')
      expect(site.download_file('/', destination: target, overwrite: true)).to eq(5)
      expect(File.read(target)).to eq('hello')
      expect(Dir.children(dir)).to eq(['page'])
    end
  end

  it 'leaves the existing file alone on a failed overwrite' do
    Dir.mktmpdir do |dir|
      target = File.join(dir, 'page')
      File.write(target, 'existing')
      serve(1, 1)
      expect { site.download_file('/docs/', destination: target, overwrite: true) }.to raise_error(IcAgent::VerificationError)
      expect(File.read(target)).to eq('existing')
      expect(Dir.children(dir)).to eq(['page'])
    end
  end

  it 'reports incomplete destination writes' do
    serve(0)
    expect { site.download_to('/', io: double(write: 2)) }.to raise_error(IOError)
  end

  it 'verifies a complete root document' do
    serve(0)
    expect(site.download_site('/')).to eq('hello')
  end
  it 'joins two certified ranges at an exact directory path' do
    serve(1, 2)
    expect(site.download_site('/docs/')).to eq('hello')
  end
  [[1, 1], [2], [0], [1, 0]].each do |order|
    it "refuses gaps, overlaps or path changes #{order}" do
      serve(*order)
      expect { site.download_site('/docs/') }.to raise_error(IcAgent::VerificationError)
    end
  end
  %w[content-range etag content-type ic-certificateexpression].each do |header|
    it "rejects a changed #{header}" do
      vectors[1]['headers'][header] += '!'
      serve(1)
      expect { site.download_site('/docs/') }.to raise_error(IcAgent::VerificationError)
    end
  end
  it 'rejects tampered final bytes' do
    vectors[2]['body'] = 'xx'
    serve(1, 2)
    expect { site.download_site('/docs/') }.to raise_error(IcAgent::VerificationError)
  end
  it 'enforces one call limit' do
    serve(1)
    expect { site.download_site('/docs/', max_calls: 1) }.to raise_error(IcAgent::ProtocolError)
  end
  ['', '/./', '/foo/../', '/a?b', '//', '/%2e', 'foo', '/a//b'].each do |path|
    it "rejects unsupported site path #{path.inspect}" do
      expect { site.download_site(path) }.to raise_error(ArgumentError)
    end
  end
end
