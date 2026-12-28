# frozen_string_literal: true

require 'ic_agent'
require 'json'
require 'bls'

def measure(count)
  count.times { yield }
  runs = Array.new(5) do
    GC.start
    initial = GC.stat(:total_allocated_objects)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    count.times { yield }
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    [count / elapsed, (GC.stat(:total_allocated_objects) - initial).fdiv(count)]
  end
  runs.transpose.map { |values| values.sort[2].round(3) }
end

now = 1_800_000_000_000_000_000
time = LEB128.encode_unsigned(now).string
tree = [2, 'time'.b, [3, time.b]]
secret = SecureRandom.random_number(2**240) + 1
root = [IcAgent::BLS_DER_PREFIX + BLS.get_public_key(secret, key_type: :g2).to_hex(compressed: true)].pack('H*')
message = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(tree).unpack1('H*')
signature = [BLS.sign(message, secret, sig_type: :g1).to_hex(compressed: true)].pack('H*')
cert = IcAgent::CBOR::Tagged.new(55_799, { 'tree' => tree, 'signature' => signature })
verifier = if defined?(IcAgent::Certification)
             checker = IcAgent::Certification.new(root, clock: -> { now })
             -> { checker.verify!(cert, 'aaaaa-aa') }
           else
             agent = IcAgent::Agent.new(nil, nil, nil, 300, root)
             -> { agent.verify(cert, 'aaaaa-aa') }
           end
args = [{ type: IcAgent::Candid::BaseTypes.nat64, value: 10_000 }]
request = { 'sender' => "\x04".b, 'ingress_expiry' => now, 'request_type' => 'query' }
puts JSON.generate(
  ruby: RUBY_DESCRIPTION,
  principal: measure(5000) { IcAgent::Principal.from_str('2vxsx-fae').to_str },
  candid: measure(2000) { IcAgent::Candid.decode(IcAgent::Candid.encode(args)) },
  request_id: measure(5000) { IcAgent::Utils.to_request_id(request) },
  certificate: measure(1) { raise 'Invalid certificate' unless verifier.call }
)
