# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'stringio'

RSpec.describe 'Snapshot import' do
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.anonymous, instance_double(IcAgent::Client)) }
  let(:api) { IcAgent::Standards::Management.new(agent) }
  let(:id) { 'aaaaa-aa' }
  let(:metadata) do
    { 'wasm_module_size' => 3, 'wasm_memory_size' => 0, 'stable_memory_size' => 0,
      'globals' => [[{ 'i32' => 1 }]], 'global_timer' => [], 'certified_data' => [],
      'on_low_wasm_memory_hook_status' => [] }
  end

  around { |example| Dir.mktmpdir { |dir| @path = File.join(dir, 'snapshot'); example.run } }

  def upload(data, **opts)
    api.import_snapshot(id, metadata: metadata, sources: { wasm_module: StringIO.new(data) }.merge(opts),
                            checkpoint: @path, chunk_size: 2)
  end

  it 'rejects unsuitable input before sending' do
    expect { upload('x') }.to raise_error(IOError, /Short/)
    expect { upload('xxxx') }.to raise_error(IOError, /Oversized/)
    expect { upload('abc', wasm_chunk: [StringIO.new('bad')]) }.to raise_error(ArgumentError, /inventory/)
    expect { upload('abc', extra: []) }.to raise_error(ArgumentError, /source/)
    expect { api.upload_canister_snapshot_data(id, [1], 'x', kind: :wasm_module) }.to raise_error(ArgumentError)
    expect { api.upload_canister_snapshot_data(id, [1], 'x'.b, kind: :wasm_chunk, offset: 1) }.to raise_error(ArgumentError)
    expect { api.upload_canister_snapshot_data(id, [1], 'x'.b, kind: :wasm_module, offset: -1) }.to raise_error(ArgumentError)
    metadata['globals'] = [[]]
    expect { upload('abc') }.to raise_error(ArgumentError, /global/)
    metadata['replace_snapshot'] = [[1]]
    expect { upload('abc') }.to raise_error(ArgumentError, /replacement/)
  end

  it 'persists before HTTP, resumes by ID and does not resend a lost or rejected operation' do
    calls = []
    client = agent.client
    expect(client).to receive(:submit).once do |_, rid, _|
      calls << rid
      expect(JSON.parse(File.read(@path)).fetch('pending')).to eq(rid.unpack1('H*'))
      raise IcAgent::TransportError, 'lost'
    end
    expect { upload('abc') }.to raise_error(IcAgent::UnknownOutcomeError)
    expect { upload('abd') }.to raise_error(ArgumentError, /checkpoint/)
    agent.define_singleton_method(:resume_update) do |_, rid, _|
      raise 'Changed request ID' unless calls == [rid]

      raise IcAgent::RejectError.new(request_id: rid, reject_code: 4)
    end
    expect { upload('abc') }.to raise_error(IcAgent::RejectError)
  end

  it 'checks all segments and the chunk inventory on resume' do
    metadata['wasm_chunk_store'] = [{ 'hash' => Digest::SHA256.digest('xyz').bytes }]
    expect { upload('abc', wasm_chunk: [StringIO.new('bad')]) }.to raise_error(ArgumentError, /stored chunk/)
    chunks = [StringIO.new('xyz')]
    count = 0
    agent.define_singleton_method(:synchronous_result) do |response, _, _|
      ['replied', response]
    end
    allow(agent.client).to receive(:submit) do |_, _, body|
      method = IcAgent::CBOR.decode(body).dig('content', 'method_name')
      returns = IcAgent::Interface.new('ic').signature(method).last
      case method
      when 'upload_canister_snapshot_metadata'
        count += 1
        IcAgent::Candid.encode_bytes([{ type: returns.first, value: { 'snapshot_id' => [9] } }])
      when 'upload_canister_snapshot_data'
        count += 1
        IcAgent::Candid.encode_bytes([])
      else
        bytes = chunks_read.shift
        IcAgent::Candid.encode_bytes([{ type: returns.first, value: { 'chunk' => bytes.bytes } }])
      end
    end
    # The write succeeded, but readback failed. Resume must re-read it
    # without relying on a retained update status or submitting it again.
    expect { upload('abc', wasm_chunk: chunks) }.to raise_error(IcAgent::VerificationError)
    expect(count).to eq(2)
    expect(JSON.parse(File.read(@path))).to include('next' => 1, 'pending' => nil)
    expect(upload('abc', wasm_chunk: chunks)).to eq("\x09".b)
    expect(upload('abc', wasm_chunk: chunks)).to eq("\x09".b)
    expect { upload('abc', wasm_chunk: chunks) }.to raise_error(IcAgent::VerificationError)
    expect(count).to eq(4)
  end

  let(:chunks_read) { %w[bad ab c xyz ab c xyz bad] }

  it 'does not submit if the checkpoint directory cannot be synced' do
    expect(agent.client).not_to receive(:submit)
    allow(File).to receive(:open).and_call_original
    allow(File).to receive(:open).with(File.dirname(@path)).and_raise(Errno::EIO)
    expect { upload('abc') }.to raise_error(Errno::EIO)
  end

  it 'binds floating-point globals by their Candid representation across restarts' do
    metadata['globals'] = [[{ 'f64' => Float::NAN }], [{ 'f32' => Float::INFINITY }]]
    expect(agent.client).to receive(:submit).once.and_raise(IcAgent::TransportError, 'lost')
    expect { upload('abc') }.to raise_error(IcAgent::UnknownOutcomeError)
    agent.define_singleton_method(:resume_update) { |*| raise IcAgent::TimeoutError, 'still pending' }
    expect { upload('abc') }.to raise_error(IcAgent::TimeoutError, /pending/)
    metadata['globals'].last.first['f32'] = -Float::INFINITY
    expect { upload('abc') }.to raise_error(ArgumentError, /checkpoint/)
  end

  it 'rejects an incomplete journal instead of creating a second snapshot' do
    expect(agent.client).to receive(:submit).once.and_raise(IcAgent::TransportError, 'lost')
    expect { upload('abc') }.to raise_error(IcAgent::UnknownOutcomeError)
    state = JSON.parse(File.read(@path))
    state.delete('pending')
    File.write(@path, JSON.generate(state))
    expect { upload('abc') }.to raise_error(ArgumentError, /checkpoint/)
  end
end
