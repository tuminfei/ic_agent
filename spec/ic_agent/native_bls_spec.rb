# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::NativeBLS do
  it 'does not load libraries by search path or accept arbitrary verifiers' do
    expect { described_class.new('lib.so') }.to raise_error(ArgumentError)
    expect { IcAgent::Certification.new('root', native_bls: Object.new) }.to raise_error(ArgumentError)
  end
end
