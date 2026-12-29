# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::NativeBLS do
  it 'does not load libraries by search path or accept arbitrary verifiers' do
    client = instance_double(IcAgent::Client)
    expect(client).not_to receive(:submit)
    expect { IcAgent::Agent.new(IcAgent::Identity.anonymous, client, native_bls: true) }.to raise_error(ArgumentError)
    expect { described_class.new('lib.so') }.to raise_error(ArgumentError)
    expect { IcAgent::Certification.new('root', native_bls: Object.new) }.to raise_error(ArgumentError)
  end
end
