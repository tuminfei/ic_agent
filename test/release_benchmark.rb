# frozen_string_literal: true

# Run from the checkout being measured, using its frozen bundle.
require File.expand_path('spec/support/offline', Dir.pwd)
Offline.verify!
require 'ic_agent'
require 'json'

def sample(name, count, rounds = 5)
  yield if rounds > 1
  rows = Array.new(rounds) do
    GC.start
    initial = GC.stat(:total_allocated_objects)
    wall = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
    count.times { yield }
    cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
    wall = Process.clock_gettime(Process::CLOCK_MONOTONIC) - wall
    objects = GC.stat(:total_allocated_objects) - initial
    [cpu * 1e6 / count, wall * 1e6 / count, objects.fdiv(count)]
  end
  puts JSON.generate(name: name, iterations: count, version: IcAgent::VERSION, ruby: RUBY_DESCRIPTION,
                     median: rows.transpose.map { |xs| xs.sort[rounds / 2].round(3) }, samples: rows)
end

$stdout.sync = true
small = "service : {\n  f : (text) -> (text) query;\n}"
deep = "service : {\n  f : (#{'opt ' * 16}nat) -> ();\n}"
sample('actor', 30) { raise unless IcAgent::Actor.new(Object.new, 'offline', small).respond_to?(:f) }
sample('nested', 10) { raise unless IcAgent::Actor.new(Object.new, 'offline', deep).respond_to?(:f) }
sample('interface', 50) { raise unless IcAgent::Interface.new('ICRC-1').signature('icrc1_balance_of').first == :query_raw }
args = [{ type: IcAgent::Candid::BaseTypes.nat64, value: 10_000 }]
sample('nat64', 500) { raise unless IcAgent::Candid.decode(IcAgent::Candid.encode(args)).first.fetch('value') == 10_000 }
text = 'x' * (1024 * 1024)
fields = [{ type: IcAgent::Candid::BaseTypes.text, value: text }]
sample('text', 3) do
  bytes = IcAgent::Candid.encode_bytes(fields)
  raise unless bytes.bytesize == text.bytesize + 10 && IcAgent::Candid.decode_bytes(bytes).first.fetch('value') == text
end
fixture = JSON.parse(File.read('test/interop/certificates.json'))
cert = IcAgent::CBOR.decode([fixture.fetch('samples').fetch('fresh')].pack('H*'))
checker = IcAgent::Certification.new([fixture.fetch('root')].pack('H*'), clock: -> { fixture.fetch('time_ns') })
sample('certificate', 1) { raise unless checker.verify!(cert, 'aaaaa-aa') }
input = { 'sender' => "\x04".b, 'ingress_expiry' => fixture.fetch('time_ns'), 'request_type' => 'query' }
sample('request_id', 1000) { raise unless IcAgent::Utils.to_request_id(input).bytesize == 32 }
body = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'status' => 'replied', 'reply' => { 'arg' => 'ok'.b } }))
client = Object.new
client.define_singleton_method(:query) { |*| sleep 0.02; body }
agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, verify_query_signatures: false)
requests = Array.new(16) { ['aaaaa-aa', 'read', '4449444c0000'] }
sample('serial16', 1) { raise unless requests.map { |r| agent.query_raw(*r) } == ['ok'] * 16 }
if agent.respond_to?(:query_many)
  sample('batch16', 1) { raise unless agent.query_many(requests, concurrency: 4).map(&:value) == ['ok'] * 16 }
end
source = File.read('spec/ic_agent/canister_spec.rb').split("<<~DIDL_DOC\n", 2).last.split(/^ +DIDL_DOC$/, 2).first.gsub(/^      /, '')
sample('governance', 1, 1) { raise unless IcAgent::Actor.new(Object.new, 'offline', source).respond_to?(:list_neurons) }
Offline.verify!
