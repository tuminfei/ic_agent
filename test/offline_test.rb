# frozen_string_literal: true

require_relative '../spec/support/offline'

Offline.verify!
checks = [
  -> { Net::HTTP.new('example.invalid', 443, nil).start },
  -> { TCPSocket.new('192.0.2.1', 80) },
  -> { Socket.tcp('192.0.2.1', 443) },
  -> { Socket.open(:INET, :STREAM) { |s| s.connect_nonblock(Socket.sockaddr_in(80, '192.0.2.1')) } },
  -> { UDPSocket.open { |s| s.send('test', 0, '192.0.2.1', 53) } }
]
checks.each do |check|
  check.call
  abort 'Connection was not blocked'
rescue Offline::Blocked
  next
end
begin
  Offline.verify!
  abort 'A swallowed network error must fail the suite'
rescue Offline::Blocked
  puts "PASS: #{checks.size} blocked transports and final audit"
end
