require 'spec_helper'

describe IcAgent::VERSION do
  it 'IcAgent::VERSION' do
    expect(IcAgent::VERSION).to eql('1.0.0.rc1')
  end
end
