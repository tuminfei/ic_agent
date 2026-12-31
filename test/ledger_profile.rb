# frozen_string_literal: true

# Synthetic decoded pages only. This benchmark simulates the certificate
# check and uses a separate SHA-256 construction for the two map entries.
require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'
require 'tempfile'

count = Integer(ARGV.fetch(0))
mode = ARGV.fetch(1)
abort unless [10_000, 50_000].include?(count) && %w[memory spool].include?(mode)
hash = Digest::SHA256.method(:digest)
memo = 'a'.b * 128
field = hash.call('memo') + hash.call(memo)
parent = hash.call('phash')
tip = count.times.reduce(nil) do |previous, _|
  hash.call(previous ? [field, parent + hash.call(previous)].sort.join : field)
end
tree = [1, [2, 'last_block_hash'.b, [3, tip]],
        [2, 'last_block_index'.b, [3, LEB128.encode_unsigned(count - 1).string.b]]]
cursor = 0
previous = nil
agent = Object.new
agent.define_singleton_method(:query_raw) do |_id, name, *_|
  if name == 'icrc3_get_tip_certificate'
    [{ 'value' => [{ 'certificate' => [160], 'hash_tree' => IcAgent::CBOR.encode(tree).bytes }] }]
  else
    raise unless name == 'icrc3_get_blocks'
    rows = Array.new(100) do
      map = [['memo', { 'Blob' => memo.bytes }]]
      map << ['phash', { 'Blob' => previous.bytes }] if previous
      previous = hash.call(previous ? [field, parent + hash.call(previous)].sort.join : field)
      cursor += 1
      { 'id' => cursor - 1, 'block' => { 'Map' => map } }
    end
    [{ 'value' => { 'log_length' => count, 'blocks' => rows, 'archived_blocks' => [] } }]
  end
end
verifier = Object.new
verifier.define_singleton_method(:certified_data!) { |*| true }
chain = IcAgent::Standards::Ledger.const_get(:ChainReplay).new(agent, '2vxsx-fae', verifier)
delivered = 0
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
Tempfile.create(anonymous: true, binmode: true) do |file|
  chain.replay(count: count, requests: 1000, bytes: 16 << 20, start: 0, spool: mode == 'spool' ? file : nil) do |i, block, digest|
    abort unless i == delivered && block.frozen? && (i < count - 1 || digest == tip)
    delivered += 1
  end
  abort unless delivered == count
  puts JSON.generate(count: count, mode: mode, seconds: Process.clock_gettime(Process::CLOCK_MONOTONIC) - start,
                     disk: file.size, tip: tip.unpack1('H*'))
end
Offline.verify!
