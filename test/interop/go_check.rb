# frozen_string_literal: true

require 'ic_agent'
require 'json'
require 'open3'

module GoPeer
  module_function

  def run(**fields)
    binary = ENV.fetch('IC_GO_CHECK', File.join(__dir__, 'go/peer'))
    output, _, status = Open3.capture3(binary, stdin_data: JSON.generate(fields))
    abort "Go replay failed for #{fields.fetch(:type, 'certificate')}" unless status.success?

    output.strip
  end

  def identity(type, identity, arg, signature, expected)
    pem = identity.to_pem
    pem = OpenSSL::PKey.read(pem).to_pem if %w[secp256k1 p256].include?(type)
    sender, signed, request, encoded, public_key = run(type: type, pem: pem, arg: arg, ruby: signature).lines.map(&:strip)
    abort 'Go DER mismatch' unless public_key == identity.der_pubkey.unpack1('H*')
    abort 'Go principal or request mismatch' unless [sender, request] == expected
    bytes = [signed].pack('H*')
    abort 'Go signature mismatch' unless identity.verify('ic-agent-ruby-fixture'.b, bytes) && !identity.verify('changed'.b, bytes)
    abort 'Go Candid mismatch' unless encoded == arg && IcAgent::Candid.decode(encoded).first['value'] == '测试'

    puts "PASS Go #{type}: sender, signatures, request ID, bidirectional Candid"
  end

  def vectors
    failed = []
    t = IcAgent::Candid::BaseTypes
    {
      empty: [], blob: [t.vec(t.nat8), [0, 128, 255]], opt: [t.opt(t.text), ['ok']],
      variant: [t.variant('ok' => t.text), { 'ok' => 'yes' }],
      record: [t.record('名' => t.text), { '名' => '值' }], nat: [t.nat, 2**128 + 1]
    }.each do |name, (type, value)|
      arg = IcAgent::Candid.encode(type ? [{ type: type, value: value }] : [])
      encoded = run(type: name, arg: arg)
      decoded = IcAgent::Candid.decode(encoded, type ? [type] : [])
      raise "Go mismatch" unless arg == encoded && decoded.map { |v| v.fetch('value') } == (type ? [value] : [])

      puts "PASS Go Candid #{name}"
    rescue StandardError, SystemExit => e
      warn "FAIL Go Candid #{name} (#{e.class})"
      failed << name
    end
    abort "Failed Go vectors: #{failed.join(', ')}" unless failed.empty?
  end
end
