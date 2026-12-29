# frozen_string_literal: true

# Offline allocation probe. Only the input, checkpoint and segment loop are real.
# The synthetic client answers in memory and does not measure replica costs.
require 'ic_agent'
require 'tmpdir'
require 'json'

size = Integer(ARGV.fetch(0)) << 20
abort 'Expected 1..1024 MiB' unless size.between?(1 << 20, 1 << 30)
chunk = 1 << 19
record = IcAgent::Candid::BaseTypes.record('chunk' => IcAgent::Candid::BaseTypes.blob)
data = IcAgent::Candid.encode_bytes([{ type: record, value: { "chunk" => "\0".b * chunk } }])
id_type = IcAgent::Interface.new('ic').signature('upload_canister_snapshot_metadata').last.first
created = IcAgent::Candid.encode_bytes([{ type: id_type, value: { 'snapshot_id' => [1] } }])
empty = IcAgent::Candid.encode_bytes([])
calls = 0
client = Object.new
client.define_singleton_method(:submit) do |_, _, body|
  calls += 1
  case IcAgent::CBOR.decode(body).dig('content', 'method_name')
  when 'upload_canister_snapshot_metadata' then created
  when 'upload_canister_snapshot_data' then empty
  when 'read_canister_snapshot_data' then data
  else raise 'Unexpected operation'
  end
end
agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
agent.define_singleton_method(:synchronous_result) { |bytes, _, _| ['replied', bytes] }
api = IcAgent::Standards::Management.new(agent)
metadata = { 'wasm_module_size' => chunk, 'wasm_memory_size' => 0, 'stable_memory_size' => size,
             'globals' => [], 'global_timer' => [], 'certified_data' => [], 'on_low_wasm_memory_hook_status' => [] }
Dir.mktmpdir do |dir|
  Tempfile.create('module', dir, binmode: true) do |mod|
    mod.truncate(chunk)
    Tempfile.create('stable', dir, binmode: true) do |io|
      io.truncate(size)
      result = api.import_snapshot('aaaaa-aa', metadata: metadata, sources: { wasm_module: mod, stable_memory: io },
                                                checkpoint: File.join(dir, 'state'))
      abort 'Wrong segment count' unless result.bytes == [1] && calls == 1 + 2 * (1 + size / chunk)
      puts JSON.generate(stable_bytes: size, chunk_bytes: chunk, calls: calls)
    end
  end
end
