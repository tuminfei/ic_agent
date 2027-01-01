# frozen_string_literal: true

require_relative '../public_fixture'

adapter = IcAgent::HttpTransport.new('http://127.0.0.1')
def adapter.request(_method, _path, body: nil, read_timeout: 30)
  raise IcAgent::ResponseLimitError
end
id = SecureRandom.random_bytes(32)
begin
  IcAgent::Client.new(transport: adapter).submit('aaaaa-aa', id, ''.b)
  raise 'Expected an unknown outcome'
rescue IcAgent::UnknownOutcomeError => error
  raise unless error.request_id == id # reconcile, never resubmit
end

puts 'PASS oversize update'
