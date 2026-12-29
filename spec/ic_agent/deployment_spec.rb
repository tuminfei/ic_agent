# frozen_string_literal: true

require 'spec_helper'
require 'tempfile'

RSpec.describe IcAgent::Deployment do
  let(:id) { '2vxsx-fae' }
  let(:store) { 'rrkah-fqaaa-aaaaa-aaaaq-cai' }
  let(:agent) { instance_double(IcAgent::Agent, verify_query_signatures?: true, get_principal: IcAgent::Principal.from_str(id)) }
  before { allow(agent).to receive(:clone).with(freeze: false).and_return(agent) }
  let(:deployment) { described_class.new(agent, id) }
  let(:header) { [0, 97, 115, 109, 1, 0, 0, 0].pack('C*') }
  let(:path) { File.expand_path('../../test/pocketic/counter.wasm', __dir__) }
  let(:rid) { 'i'.b * 32 }

  def fixture(bytes)
    Tempfile.create('module') do |file|
      file.binmode
      file.write(bytes)
      file.flush
      yield file.path
    end
  end

  it 'refuses unverified deployment history before any submission' do
    unsafe = IcAgent::Agent.new(IcAgent::Identity.new, Object.new, verify_query_signatures: false)
    expect { described_class.new(unsafe, id) }.to raise_error(ArgumentError, /verified queries/)
  end

  it 'preflights sections and hashes the submitted compressed bytes' do
    data = Zlib.gzip(header)
    fixture(data) { |file| expect(deployment.plan(file).module_hash).to eq(Digest::SHA256.digest(data)) }
    fixture(data + 'x') { |file| expect { deployment.plan(file) }.to raise_error(ArgumentError) }
    [[2, 201], [7, 1101]].each do |section, count|
      body = LEB128.encode_unsigned(count).string.b + 'a'.b * count
      bytes = header + section.chr + LEB128.encode_unsigned(body.size).string.b + body
      fixture(bytes) { |file| expect { deployment.plan(file) }.to raise_error(ArgumentError, /count/) }
    end
    fixture(header + [0, 4, 1].pack('C*')) { |file| expect { deployment.plan(file) }.to raise_error(ArgumentError) }
    expect { deployment.plan(path, persistence: :keep) }.to raise_error(ArgumentError)
  end

  it 'routes chunks to storage and install to target with ordered hashes' do
    service = IcAgent::Standards::Management.new(agent)
    digest = Digest::SHA256.digest('x')
    expect(agent).to receive(:submit_update).with('aaaaa-aa', 'upload_chunk', anything, anything, store)
    service.upload_chunk(store, 'x'.b)
    expect(agent).to receive(:submit_update) do |_, method, payload, _, route|
      expect([method, route]).to eq(['install_chunked_code', id])
      inputs = IcAgent::Interface.new('ic').signature(method)[1]
      record = IcAgent::Candid.decode(payload, inputs).first['value']
      expect(record['store_canister']).to eq([store])
      expect(record['target_canister']).to eq(id)
      expect(record['chunk_hashes_list']).to eq([{ 'hash' => digest.bytes }] * 2)
    end
    service.install_chunked_code(id, store: store, hashes: [digest, digest], module_hash: Digest::SHA256.digest('xx'))
    expect { service.upload_chunk(store, 'x' * 1_048_577) }.to raise_error(ArgumentError)
  end

  it 'stops before writes across subnets' do
    other = described_class.new(agent, id, store: store)
    allow(agent).to receive(:read_state_raw).and_return(:cert)
    allow(IcAgent::Certificate).to receive(:delegation).and_return({ 'subnet_id' => 'a' }, { 'subnet_id' => 'b' })
    expect { other.execute(other.plan(path)) }.to raise_error(IcAgent::VerificationError)
  end

  it 'skips known chunks and reports a lost installation once with the original route and ID' do
    plan = deployment.plan(path)
    listing = [{ 'value' => [{ 'hash' => plan.module_hash.bytes }] }]
    expect(agent).to receive(:submit_update).with(anything, 'stored_chunks', anything, anything, id)
                                           .and_return(double(wait: listing, request_id: rid))
    allow(agent).to receive(:query_raw).and_return([{ 'value' => { 'total_num_changes' => 0 } }])
    expect(agent).to receive(:submit_update).with(anything, 'install_chunked_code', anything, anything, id).once
                                           .and_raise(IcAgent::UnknownOutcomeError.new('lost', request_id: rid))
    seen = []
    expect { deployment.execute(plan) { |*args| seen << args } }.to raise_error(IcAgent::UnknownOutcomeError)
    expect(seen.last).to eq([:install_chunked_code, id, id, rid])
  end

  it 'rejects an incorrect returned chunk hash before installing' do
    listing = double(wait: [{ 'value' => [] }], request_id: rid)
    bad = double(wait: [{ 'value' => { 'hash' => [0] * 32 } }], request_id: rid)
    expect(agent).to receive(:submit_update).twice.and_return(listing, bad)
    expect { deployment.execute(deployment.plan(path)) }.to raise_error(IcAgent::VerificationError, /digest/)
  end

  it 'retains recovery IDs if a receipt recorder fails after submit or on response loss' do
    expect(agent).to receive(:submit_update).once.and_return(double(request_id: rid))
    expect { deployment.execute(deployment.plan(path)) { raise IOError } }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
      expect(e.request_id).to eq(rid)
    end
    lost = IcAgent::UnknownOutcomeError.new('lost', request_id: rid)
    expect(agent).to receive(:submit_update).once.and_raise(lost)
    expect { deployment.execute(deployment.plan(path)) { raise IOError } }.to raise_error(lost)
  end

  it 'reads legacy required variants through optional fields and rejects unknown cases' do
    t = IcAgent::Candid::BaseTypes
    type = t.variant('ok' => t.null)
    wire = IcAgent::Candid.encode_bytes([{ type: type, value: { 'ok' => nil } }])
    expect(IcAgent::Candid.decode_bytes(wire, t.opt(type)).first['value']).to eq([{ 'ok' => nil }])
    expect { IcAgent::Candid.decode_bytes(wire, t.opt(t.variant('other' => t.null))) }.to raise_error(IcAgent::ValueError)
  end

  it 'checks the history delta and optional argument digest after a certified install' do
    plan = deployment.plan(path)
    listing = double(wait: [{ 'value' => [{ 'hash' => plan.module_hash.bytes }] }], request_id: rid)
    installed = double(wait: [], request_id: rid)
    allow(agent).to receive(:submit_update).and_return(listing, installed, listing, installed, listing, installed)
    allow(IcAgent::SystemState).to receive(:canister_module_hash).and_return(plan.module_hash.unpack1('H*'))
    details = { 'module_hash' => plan.module_hash.bytes, 'args_hash' => [], 'mode' => { 'install' => nil } }
    after = { 'total_num_changes' => 2, 'recent_changes' => [{ 'details' => [{ 'code_deployment' => details }] }] }
    before = [{ 'value' => { 'total_num_changes' => 1 } }]
    reply = [{ 'value' => after }]
    allow(agent).to receive(:query_raw).and_return(before, reply, before, reply, before, reply)
    expect(deployment.execute(plan).history).to eq(:args_hash_unavailable)
    details['args_hash'] = [[1] * 32]
    expect { deployment.execute(plan) }.to raise_error(IcAgent::VerificationError, /Argument/) { |e| expect(e.request_id).to eq(rid) }
    after['total_num_changes'] = 3
    expect { deployment.execute(plan) }.to raise_error(IcAgent::VerificationError, /inconclusive/)
  end

  it 'decodes empty legacy change lists with the same optional variant view as populated lists' do
    t = IcAgent::Candid::BaseTypes
    detail = t.variant('install' => t.null)
    old = t.vec(t.record('details' => detail))
    current = t.vec(t.record('details' => t.opt(detail)))
    wire = IcAgent::Candid.encode_bytes([{ type: old, value: [] }])
    expect(IcAgent::Candid.decode_bytes(wire, current).first['value']).to eq([])
    wrong = t.vec(t.record('details' => t.opt(t.variant('other' => t.null))))
    expect { IcAgent::Candid.decode_bytes(wire, wrong) }.to raise_error(IcAgent::ValueError)
  end

  it 'distinguishes a rejected history query from a rejected installation' do
    plan = deployment.plan(path)
    listing = double(wait: [{ 'value' => [{ 'hash' => plan.module_hash.bytes }] }], request_id: rid)
    installed = double(wait: [], request_id: rid)
    expect(agent).to receive(:submit_update).twice.and_return(listing, installed)
    expect(agent).to receive(:query_raw).ordered.and_return([{ 'value' => { 'total_num_changes' => 0 } }])
    allow(IcAgent::SystemState).to receive(:canister_module_hash).and_return(plan.module_hash.unpack1('H*'))
    expect(agent).to receive(:query_raw).ordered.and_raise(IcAgent::RejectError.new(request_id: 'r'.b * 32))
    expect { deployment.execute(plan) }.to raise_error(IcAgent::VerificationError) do |e|
      expect(e.request_id).to eq(rid)
      expect(e.cause_class).to eq(IcAgent::RejectError)
    end
  end

  it 'rejects non-Candid replies at every deployment stage and keeps the write ID' do
    plan = deployment.plan(path)
    listing = double(wait: [{ 'value' => [] }], request_id: rid)
    invalid = double(wait: 'invalid'.b, request_id: rid)
    present = double(wait: [{ 'value' => [{ 'hash' => plan.module_hash.bytes }] }], request_id: rid)
    expect(agent).to receive(:submit_update).exactly(5).times.and_return(invalid, listing, invalid, present, invalid)
    allow(agent).to receive(:query_raw).and_return([{ 'value' => { 'total_num_changes' => 0 } }])
    3.times do
      expect { deployment.execute(plan) }.to raise_error(IcAgent::ProtocolError) { |e| expect(e.request_id).to eq(rid) }
    end
  end

  it 'never submits after cancellation or an exhausted preflight budget' do
    plan = deployment.plan(path)
    expect(agent).not_to receive(:submit_update)
    expect { deployment.execute(plan, timeout: 0) }.to raise_error(IcAgent::TimeoutError)
    expect { deployment.execute(plan, cancelled: -> { true }) }.to raise_error(IcAgent::TimeoutError)
    expect { deployment.execute(plan, timeout: Float::NAN) }.to raise_error(ArgumentError)
  end

  it 'records the route and ID before cancellation and never retries an outstanding update' do
    cancelled = false
    receipt = double(request_id: rid)
    expect(receipt).not_to receive(:wait)
    expect(agent).to receive(:submit_update).once.with(anything, 'stored_chunks', anything, anything, id,
                                                      timeout: be_between(0, 5), cancelled: kind_of(Proc)).and_return(receipt)
    events = []
    expect do
      deployment.execute(deployment.plan(path), timeout: 5, cancelled: -> { cancelled }) do |*event|
        events << event
        cancelled = true
      end
    end.to raise_error(IcAgent::UnknownOutcomeError) { |e| expect(e.request_id).to eq(rid) }
    expect(events).to eq([[:stored_chunks, id, id, rid]])
  end

  it 'keeps the submitted ID when cancellation checks fail before or during a receipt wait' do
    [1, 2, 3].each do |fail_at|
      client = instance_double(IcAgent::Client)
      writer = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
      operation = described_class.new(writer, id)
      sent = []
      expect(client).to receive(:submit).once do |_, request_id, _|
        sent << request_id
        IcAgent::HttpTransport::Response.new(202, {}, ''.b)
      end
      checks = 0
      cancelled = lambda do
        checks += 1 unless sent.empty?
        raise IOError, 'private cancellation details' if checks == fail_at

        false
      end
      expect { operation.execute(operation.plan(path), cancelled: cancelled) }.to raise_error(IcAgent::UnknownOutcomeError) do |e|
        expect(e.request_id).to eq(sent.fetch(0))
        expect(e.cause_class).to eq(IOError)
        expect(e.message).not_to include('private')
        expect(e.cause).to be_nil
      end
    end
  end

  it 'stops before submission if the cancellation source fails' do
    expect(agent).not_to receive(:submit_update)
    expect { deployment.execute(deployment.plan(path), cancelled: -> { raise IOError, 'private details' }) }
      .to raise_error(IcAgent::AgentError, /Cancellation check failed/) do |e|
      expect(e.request_id).to be_nil
      expect(e.cause_class).to eq(IOError)
      expect(e.cause).to be_nil
    end
  end
end
