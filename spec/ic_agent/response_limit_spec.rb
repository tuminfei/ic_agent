# frozen_string_literal: true

RSpec.describe 'Transport response budgets' do
  [0, -1, 1.5, '8', false].each do |limit|
    [IcAgent::AgentConfig, IcAgent::Client].each do |klass|
      it "rejects #{limit.inspect} on #{klass}" do
        expect { klass.new(max_response_bytes: limit) }.to raise_error(ArgumentError)
      end
    end
  end

  def limited_client(limit)
    stubs = Faraday::Adapter::Test::Stubs.new
    stubs.get('/api/v2/status') { [200, {}, "a\xff".b] }
    connection = Faraday.new(url: 'http://localhost') { |f| f.adapter :test, stubs }
    IcAgent::Client.new(transport: IcAgent::HttpTransport.new('http://localhost', connection: connection, max_response_bytes: limit))
  end

  it 'counts binary bytes at the limit' do
    expect(limited_client(2).status).to eq("a\xff".b)
  end

  it 'rejects oversized adapter responses' do
    expect { limited_client(1).status }.to raise_error(IcAgent::ResponseLimitError)
  end

  it 'never retries an oversized submit' do
    adapter = double
    expect(adapter).to receive(:request).once.and_raise(IcAgent::ResponseLimitError)
    expect { IcAgent::Client.new(transport: adapter).submit('aaaaa-aa', 'r'.b * 32, 'data') }
      .to raise_error(IcAgent::UnknownOutcomeError) { |error| expect(error.request_id).to eq('r' * 32) }
  end
end
