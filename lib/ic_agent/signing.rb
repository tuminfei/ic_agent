# frozen_string_literal: true

require 'openssl'
require 'ed25519'
require 'rbsecp256k1'
require_relative 'errors'

module IcAgent
  module Signing
    P256_PREFIX = ['3059301306072a8648ce3d020106082a8648ce3d03010703420004'].pack('H*').freeze
    private_constant :P256_PREFIX

    module_function

    def verify(der, message, signature)
      return false unless signature.is_a?(String) && signature.bytesize == 64

      if der.is_a?(String) && der.bytesize == 91 && der.b.start_with?(P256_PREFIX)
        key = OpenSSL::PKey.read(der)
        return false unless key.check_key && key.public_to_der == der.b

        pair = signature.b.unpack('a32a32').map { |part| OpenSSL::ASN1.Integer(OpenSSL::BN.new(part, 2)) }
        return key.verify('SHA256', OpenSSL::ASN1.Sequence(pair).to_der, message)
      end

      case der
      when /\A\x30\x2a/n
        return false unless der.bytesize == 44 && der.start_with?([IC_PUBKEY_ED_DER_HEAD].pack('H*'))

        Ed25519::VerifyKey.new(der.byteslice(-32, 32)).verify(signature, message)
      else
        return false unless der.bytesize == 88 && der.start_with?([IC_PUBKEY_SECP_DER_HERD].pack('H*'))

        Secp256k1::Context.create.verify(Secp256k1::Signature.from_compact(signature),
                                        Secp256k1::PublicKey.from_data(der.byteslice(-65, 65)),
                                        Digest::SHA256.digest(message))
      end
    rescue OpenSSL::OpenSSLError, Ed25519::VerifyError, Secp256k1::Error, ArgumentError
      false
    end
  end

  class ExternalIdentity
    attr_reader :der_pubkey

    def initialize(der_pubkey, &signer)
      raise ArgumentError, 'Missing signer' unless signer

      @der_pubkey = der_pubkey.b.freeze
      @signer = signer
    end

    def sender
      Principal.self_authenticating(@der_pubkey)
    end

    def sign(message)
      signature = @signer.call(message.b.freeze)
      raise VerificationError, 'Signer returned an invalid signature' unless Signing.verify(@der_pubkey, message, signature)

      [@der_pubkey, signature.b]
    rescue StandardError => e
      raise VerificationError.new('External signing failed', cause_class: e.class), cause: nil
    end

    def inspect
      '#<IcAgent::ExternalIdentity>'
    end
    alias to_s inspect
  end
end
