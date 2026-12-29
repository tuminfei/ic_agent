# frozen_string_literal: true

require 'tmpdir'
require 'stringio'
require 'open3'

module ImportCheck
  def self.sources(service, id, snapshot, metadata)
    sources = {}
    %i[wasm_module wasm_memory stable_memory].each do |kind|
      size = metadata.fetch("#{kind}_size")
      next if size.zero?

      io = StringIO.new(''.b)
      service.download_snapshot(id, snapshot, io: io, length: size, kind: kind)
      sources[kind] = io
    end
    sources[:wasm_chunk] = metadata.fetch('wasm_chunk_store').map do |chunk|
      receipt = service.read_snapshot_chunk(id, snapshot, chunk.fetch('hash').pack('C*'))
      StringIO.new(receipt.wait.dig(0, 'value', 'chunk'))
    end
    sources
  end

  def self.run(agent, service, id, snapshot, metadata)
    inputs = sources(service, id, snapshot, metadata)
    Dir.mktmpdir do |dir|
      options = { metadata: metadata, sources: inputs, checkpoint: File.join(dir, 'import.json') }
      client = agent.client.clone(freeze: false)
      counts = Hash.new(0)
      client.define_singleton_method(:submit) do |route, rid, body|
        result = super(route, rid, body)
        name = IcAgent::CBOR.decode(body).fetch('content').fetch('method_name')
        if name.start_with?('upload_canister_snapshot')
          checkpoint = JSON.parse(File.read(options.fetch(:checkpoint)))
          raise 'Late checkpoint' unless checkpoint['pending'] == rid.unpack1('H*')

          counts[name] += 1
          raise IcAgent::TransportError, 'Dropped response' if counts[name] == 1
        end
        result
      end
      2.times do
        api = IcAgent::Agent.new(agent.identity, client, nil, 240, agent.root_key)
        IcAgent::Standards::Management.new(api).import_snapshot(id, **options)
        abort 'Expected lost response'
      rescue IcAgent::UnknownOutcomeError => e
        abort 'Wrong pending ID' unless JSON.parse(File.read(options[:checkpoint]))['pending'] == e.request_id.unpack1('H*')
      end
      # Transfer the disposable local controller only via an anonymous pipe.
      data = JSON.generate([agent.identity.to_pem, agent.root_key.unpack1('H*'), id, snapshot, options[:checkpoint]])
      output, status = Open3.capture2(RbConfig.ruby, __FILE__, ARGV.fetch(0), stdin_data: data)
      abort 'Child resume failed' unless status.success?

      copy = JSON.parse(output).pack('C*')
      abort 'Unexpected submission counts' unless counts.values == [1, 1]
      abort 'Reused source snapshot' if copy.bytes == snapshot
      abort 'Resume replaced snapshot' unless service.import_snapshot(id, **options) == copy
      service.delete_canister_snapshot(id, copy).wait
    end
    puts 'PASS PocketIC snapshot import, readback and resume'
  end
end

if $PROGRAM_NAME == __FILE__
  require 'ic_agent'
  port = Integer(ARGV.fetch(0))
  abort 'Invalid test port' unless port.between?(1, 65_535)
  pem, root, id, snapshot, path = JSON.parse($stdin.read)
  root = [root].pack('H*')
  abort 'Expected a local root' if root == IcAgent::IC_ROOT_KEY
  client = IcAgent::Client.new("http://127.0.0.1:#{port}")
  agent = IcAgent::Agent.new(IcAgent::Identity.from_pem(pem), client, nil, 240, root)
  api = IcAgent::Standards::Management.new(agent)
  metadata = api.read_canister_snapshot_metadata(id, snapshot).wait.dig(0, 'value')
  inputs = ImportCheck.sources(api, id, snapshot, metadata)
  result = api.import_snapshot(id, metadata: metadata, sources: inputs, checkpoint: path)
  puts JSON.generate(result.bytes)
end
