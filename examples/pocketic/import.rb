# frozen_string_literal: true

require_relative 'local'
require 'tmpdir'
require 'tempfile'

agent, = LocalExample.connect
api = IcAgent::Standards::Management.new(agent)
options = %w[amount settings specified_id sender_canister_version].to_h { |key| [key, []] }
created = api.call('provisional_create_canister_with_cycles', options, subnet: ENV.fetch('EXAMPLE_SUBNET'))
id = created.fetch('canister_id')
# An empty Wasm module with no heap, stable memory, globals or stored chunks.
wasm = [0, 97, 115, 109, 1, 0, 0, 0].pack('C*')
# @type var empty: Array[Integer]
empty = []
metadata = { 'wasm_module_size' => wasm.bytesize, 'wasm_memory_size' => 0, 'stable_memory_size' => 0,
             'globals' => empty, 'global_timer' => empty, 'certified_data' => empty, 'on_low_wasm_memory_hook_status' => empty }
Dir.mktmpdir do |dir|
  Tempfile.create('empty', binmode: true) do |file|
    file.write(wasm)
    path = File.join(dir, 'state.json')
    upload = -> { api.import_snapshot(id, metadata: metadata, sources: { wasm_module: file }, checkpoint: path) }
    snapshot = upload.call
    raise 'Created another snapshot' unless upload.call == snapshot

    api.delete_canister_snapshot(id, snapshot).wait
  end
end
puts 'PASS import and readback, no restore'
