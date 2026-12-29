# frozen_string_literal: true

require 'open3'
require 'tmpdir'

module SignedUpdateCheck
  def self.run(signer, receiver, id, arg, port, root)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'pending')
      request = signer.sign_update(id, 'increment', arg)
      client = receiver.client
      submit = client.method(:submit)
      sends = 0
      client.define_singleton_method(:submit) do |*args|
        sends += 1
        raise 'Missing record' unless File.file?(path)
        submit.call(*args)
        raise IOError, 'Simulated lost reply'
      end
      begin
        receiver.submit_signed_update(request.to_bytes, checkpoint: path, canister_id: id, sender: signer.get_principal.to_str,
                                      method_name: 'increment', argument_hash: Digest::SHA256.digest(arg), request_id: request.request_id)
        abort 'Lost response was treated as success'
      rescue IcAgent::UnknownOutcomeError => e
        abort 'Incorrect original ID' unless sends == 1 && e.request_id == request.request_id
      ensure
        client.singleton_class.remove_method(:submit)
      end
      read = signer.sign_request_status(id, request.request_id)
      out, _, result = Open3.capture3(RbConfig.ruby, __FILE__, port.to_s, path, root.unpack1('H*'),
                                     stdin_data: read.to_bytes, binmode: true)
      abort 'Recovery failed' unless result.success? && out == "2\n"
      puts 'PASS offline signed update, one send and independent status reader'
    end
  end
end

if $PROGRAM_NAME == __FILE__
  require 'ic_agent'
  client = IcAgent::Client.new("http://127.0.0.1:#{Integer(ARGV.fetch(0))}")
  agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, nil, 240, [ARGV.fetch(2)].pack('H*'))
  args = agent.signed_status_options(ARGV.fetch(1))
  result = agent.wait_signed(STDIN.binmode.read, **args)
  puts IcAgent::Candid.decode_bytes(result).first.fetch('value')
end
