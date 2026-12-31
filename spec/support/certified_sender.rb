# frozen_string_literal: true

# Synthetic root and session, never usable on mainnet.
module CertifiedSender
  module_function

  def root
    [IcAgent::BLS_DER_PREFIX + BLS.get_public_key(12345, key_type: :g2).to_hex(compressed: true)].pack('H*')
  end

  def tagged(map)
    IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, map))
  end

  def certificate(id, hash, now)
    tree = [1, [2, 'canister'.b, [2, id, [2, 'certified_data'.b, [3, hash]]]],
            [2, 'time'.b, [3, LEB128.encode_unsigned(now).string.b]]]
    msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(tree).unpack1('H*')
    sig = [BLS.sign(msg, 12345, sig_type: :g1).to_hex(compressed: true)].pack('H*')
    tagged('tree' => tree, 'signature' => sig)
  end

  def proof(msg, now)
    tree = [2, 'sig'.b, [2, Digest::SHA256.digest('seed'), [2, Digest::SHA256.digest(msg), [3, ''.b]]]]
    tagged('certificate' => certificate("\x01".b, IcAgent::Certificate.reconstruct(tree), now), 'tree' => tree)
  end

  def vector(now = Time.now.to_i * 10**9, lifetime: 900)
    key = OpenSSL::ASN1::Sequence.new([
      OpenSSL::ASN1::Sequence.new([OpenSSL::ASN1::ObjectId.new('1.3.6.1.4.1.56387.1.2')]),
      OpenSSL::ASN1::BitString.new("\x01\x01seed".b)
    ]).to_der.b
    session = IcAgent::Identity.new('07' * 32)
    link = { 'pubkey' => session.der_pubkey, 'expiration' => now + lifetime * 10**9 }
    sig = proof("\x1Aic-request-auth-delegation".b + IcAgent::Utils.to_request_id(link), now)
    chain = { 'publicKey' => key, 'delegations' => [{ 'delegation' => link, 'signature' => sig }] }
    info = { 'signer' => "\x01".b, 'info' => 'test'.b, 'sig' => proof("\x0eic-sender-infotest".b, now) }
    [session, chain, info]
  end
end
