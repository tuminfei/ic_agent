# frozen_string_literal: true

# Isolate the storage cost with synthetic, predecoded 1 MiB ranges.
# This process bypasses HTTP/proof checks. See test/pocketic/assets.rb
# for actual proof verification against the official module.
require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'
require 'tempfile'
size = Integer(ARGV.fetch(0))
mode = ARGV.fetch(1).to_sym
abort unless [32, 64].include?(size) && %i[memory tempfile].include?(mode)
chunk = ('A'.b * (1 << 20)).freeze
digest = Digest::SHA256.new
size.times { digest.update(chunk) }
expected = digest.hexdigest
gateway = IcAgent::HttpGateway.new(IcAgent::Agent.new(IcAgent::Identity.anonymous, nil), canister_id: '2vxsx-fae')
cursor = 0
gateway.define_singleton_method(:read) do |*|
  offset = cursor
  cursor += chunk.bytesize
  { 'body' => chunk, 'streaming_strategy' => [], 'upgrade' => [],
    'range' => "bytes #{offset}-#{cursor - 1}/#{size << 20}" }
end
IcAgent::HttpCertification.define_singleton_method(:site_chunk) do |_, reply, *|
  [expected, 'application/octet-stream', reply.fetch('range')]
end
GC.start
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
File.open(File::NULL, 'wb') do |out|
  bytes = gateway.download_to('/', io: out, storage: mode, max_calls: size, max_bytes: size << 20)
  abort unless bytes == size << 20
end
puts JSON.generate(mib: size, mode: mode, seconds: Process.clock_gettime(Process::CLOCK_MONOTONIC) - start)
Offline.verify!
