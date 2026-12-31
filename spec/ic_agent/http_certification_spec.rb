# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe IcAgent::HttpCertification do
  def proof(secret, v, age)
    now = (Time.now.to_i - age) * 10**9
    tree = [1, [2, 'canister'.b, [2, "\x04".b, [2, 'certified_data'.b, [3, [v.fetch('root')].pack('H*')]]]],
            [2, 'time'.b, [3, LEB128.encode_unsigned(now).string.b]]]
    msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(tree).unpack1('H*')
    sig = [BLS.sign(msg, secret, sig_type: :g1).to_hex(compressed: true)].pack('H*')
    cert = IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'tree' => tree, 'signature' => sig }))
    "certificate=:#{Base64.strict_encode64(cert)}:, tree=:#{v.fetch('tree')}:, expr_path=:#{v.fetch('path')}:, version=2"
  end

  it 'checks the Rust V2 witness and rejects nine unverified projections' do
    v = JSON.parse(File.read(File.join(__dir__, '../../test/interop/http_v2.json')))
    secret = 12345 # Synthetic test-only BLS identity.
    root = [IcAgent::BLS_DER_PREFIX + BLS.get_public_key(secret, key_type: :g2).to_hex(compressed: true)].pack('H*')
    headers = { 'IC-Certificate' => proof(secret, v, 0), 'IC-CertificateExpression' => v.fetch('expression'), 'Content-Type' => 'text/plain' }
    input = { path: '/hello', status: 200, headers: headers, body: 'hello', root_key: root, canister_id: '2vxsx-fae' }
    expect(IcAgent::HttpCertification.verify_get(**input).body).to eq('hello')
    [{ body: 'bad' }, { path: '/bye' }, { status: 404 }, { canister_id: 'aaaaa-aa' }, { root_key: IcAgent::IC_ROOT_KEY },
     { headers: headers.merge('Content-Type' => 'text/html') }, { headers: headers.merge('content-type' => 'text/plain') },
     { headers: headers.merge('IC-CertificateExpression' => '') }, { headers: headers.merge('IC-Certificate' => proof(secret, v, 600)) }].each do |change|
      expect { IcAgent::HttpCertification.verify_get(**input.merge(change)) }.to raise_error(IcAgent::VerificationError)
    end
  end
end
