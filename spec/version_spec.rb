require 'spec_helper'

describe IcAgent::VERSION do
  it 'IcAgent::VERSION' do
    expect(IcAgent::VERSION).to eql('1.15.0')
  end
end
