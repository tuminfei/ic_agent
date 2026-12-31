# frozen_string_literal: true

require 'ic_agent'
port = Integer(ARGV.fetch(0))
abort unless port.between?(1, 65_535)
client = IcAgent::Client.new("http://127.0.0.1:#{port}")
status = IcAgent::CBOR.decode(client.status)
status = status.value if status.is_a?(IcAgent::CBOR::Tagged)
root = status.fetch('root_key')
abort if root == IcAgent::IC_ROOT_KEY
agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, nil, 240, root)
archives = ARGV.drop(2)
abort unless archives.uniq.size >= 2
archives.each do |id|
  hash = IcAgent::SystemState.canister_module_hash(agent, id)
  abort "Unexpected archive module" unless hash == '64cb71381979cdfa699a17c1201b283a798c61be947592663a051856cec49f0f'
end
ledger = IcAgent::Standards::Ledger.new(agent, ARGV.fetch(1))
rows, position = ledger.certified_since(nil, count: 12)
abort unless ledger.certified_since(JSON.parse(JSON.generate(position)), count: 1).first.empty?
begin
  ledger.certified_since(position.merge('hash' => '0' * 64), count: 1)
  abort 'Checkpoint mismatch accepted'
rescue IcAgent::VerificationError
  # Expected.
end
abort unless rows.map(&:first) == (0...12).to_a
puts 'PASS verified official ledger and archives'
saved = []
ledger.sync_verified(nil, network: 'pocketic', page_size: 3) { |_, point| saved << point }
abort unless saved.map { |p| p.fetch('index') } == (0...12).to_a
restored = []
ledger.sync_verified(JSON.parse(JSON.generate(saved[3])), network: 'pocketic', page_size: 2) do |_, point|
  restored << point
end
abort unless restored == saved.drop(4)
puts 'PASS paginated certified sync and restart'
spooled = []
ledger.sync_verified(nil, network: 'pocketic', storage: :temporary_file, page_size: 2) do |block, point|
  abort unless block == rows.fetch(point.fetch('index')).last && block.frozen?
  spooled << point
end
abort unless spooled == saved
puts 'PASS temporary file replay across archives'
