# frozen_string_literal: true

require 'ic_agent'

# The launcher provides only a port and ID from its own disposable instance.
module LocalExample
  def self.connect
    port = Integer(ENV.fetch('EXAMPLE_PORT'), 10)
    abort 'Invalid local port' unless port.between?(1, 65_535)
    id = IcAgent::Principal.from_str(ENV.fetch('EXAMPLE_ID')).to_str
    client = IcAgent::Client.new("http://127.0.0.1:#{port}")
    status = IcAgent::CBOR.decode(client.status)
    status = status.value if status.is_a?(IcAgent::CBOR::Tagged)
    root = status.fetch('root_key')
    abort 'Local root required' if root == IcAgent::IC_ROOT_KEY

    agent = IcAgent::Agent.new(IcAgent::Identity.new, client, nil, 240, root)
    [agent, id]
  end

  def self.mock
    agent, id = connect
    did = File.read(File.expand_path('../ai/ai.did', __dir__))
    IcAgent::Actor.new(agent, id, did, options: IcAgent::CallOptions.new(timeout: 20))
  end
end
