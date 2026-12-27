# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Error do
  let(:client) { instance_double(IcAgent::Client) }
  let(:agent) { IcAgent::Agent.new(IcAgent::Identity.new('', 'ed25519', true), client, verify_query_signatures: false) }
  let(:args) { ['aaaaa-aa', 'fixture', '4449444c0000'] }
  let(:secret) { 'private-fixture-body' }

  def tagged(value)
    "\xd9\xd9\xf7".b + IcAgent::CBOR.encode(value)
  end

  def check_error(type, cause = nil)
    expect { yield }.to raise_error(type) do |error|
      expect(error).to be_a(IcAgent::Error)
      expect(error.request_id.bytesize).to eq(32)
      expect(error.request_id).to be_frozen
      expect(error.cause_class).to eq(cause) if cause
      expect(error.full_message + error.inspect).not_to include(secret)
    end
  end

  it 'retains the legacy rescue constants' do
    [IcAgent::AgentError, IcAgent::ValueError, IcAgent::TypeError, IcAgent::BaseException].each do |type|
      expect(type.new('legacy')).to be_a(described_class)
    end
  end

  [Faraday::ConnectionFailed, Faraday::TimeoutError].each do |failure|
    it "classifies #{failure} without exposing adapter diagnostics" do
      expect(client).to receive(:query).once.and_raise(failure, secret)
      type = failure == Faraday::TimeoutError ? IcAgent::TimeoutError : IcAgent::TransportError
      check_error(type, failure) { agent.query_raw(*args) }
    end
  end

  it 'distinguishes malformed CBOR from invalid response shape and malformed DIDL' do
    allow(client).to receive(:query).and_return(
      "\xff".b + secret, tagged('status' => 'replied'),
      tagged('status' => 'replied', 'reply' => { 'arg' => 'DIDL'.b })
    )
    check_error(IcAgent::DecodeError, IcAgent::CBOR::MalformedFormatError) { agent.query_raw(*args) }
    check_error(IcAgent::ProtocolError) { agent.query_raw(*args) }
    check_error(IcAgent::DecodeError) { agent.query_raw(*args) }
  end

  it 'preserves rejection data only through explicit accessors' do
    allow(client).to receive(:query).and_return(
      tagged('status' => 'rejected', 'reject_code' => 4, 'reject_message' => secret)
    )
    expect { agent.query_raw(*args) }.to raise_error(IcAgent::RejectError) do |error|
      expect([error.reject_code, error.reject_message]).to eq([4, secret])
      expect(error.full_message + error.inspect).not_to include(secret)
    end
  end

  it 'rejects invalid polling options before sending an update' do
    expect(client).not_to receive(:call)
    expect { agent.update_raw(*args, delay: 0) }.to raise_error(ArgumentError)
    expect { agent.update_raw(*args, typo: true) }.to raise_error(ArgumentError)
  end

  it 'reports an ambiguous submission once with the original ID' do
    sent = nil
    expect(client).to receive(:call).once do |_, id, _|
      sent = id
      raise IOError, secret
    end
    expect { agent.update_raw(*args) }.to raise_error(IcAgent::UnknownOutcomeError) do |error|
      expect(error.request_id).to eq(sent)
      expect(error.cause_class).to eq(IOError)
      expect(error.full_message).not_to include(secret)
    end
  end

  it 'retains the update ID when reading its status fails' do
    sent = nil
    expect(client).to(receive(:call).once { |_, id, _| sent = id })
    expect(client).to receive(:read_state).once.and_return("\xff".b + secret)
    expect { agent.update_raw(*args) }.to raise_error(IcAgent::DecodeError) do |error|
      expect(error.request_id).to eq(sent)
    end
  end

  it 'distinguishes polling timeout from rejection and missing terminal results' do
    expect(client).to receive(:call).exactly(3).times
    check_error(IcAgent::UnknownOutcomeError, IcAgent::TimeoutError) { agent.update_raw(*args, timeout: 0) }
    allow(agent).to receive(:poll).and_return(['rejected', secret], ['done', nil])
    check_error(IcAgent::RejectError) { agent.update_raw(*args) }
    check_error(IcAgent::UnknownOutcomeError) { agent.update_raw(*args) }
  end

  it 'sanitizes verifier diagnostics and lets interrupts propagate' do
    allow(client).to receive(:read_state).and_return(tagged('certificate' => tagged('tree' => [0])))
    allow(agent).to receive(:verify).and_raise(ArgumentError, secret)
    check_error(IcAgent::VerificationError, ArgumentError) { agent.read_state_raw(args.first, [['time']]) }
    allow(agent).to receive(:verify).and_raise(Interrupt)
    expect { agent.read_state_raw(args.first, [['time']]) }.to raise_error(Interrupt)
  end
end
