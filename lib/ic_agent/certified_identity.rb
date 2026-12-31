# frozen_string_literal: true

module IcAgent
  # Experimental. Only the first delegation may use a canister key.
  class CertifiedIdentity < DelegateIdentity
    def initialize(identity, delegation, sender_info:, root_key: IcAgent::IC_ROOT_KEY)
      @trust = root_key.b.freeze
      invalid! unless sender_info.is_a?(Hash) && sender_info.keys.sort == %w[info sig signer]
      @attributes = sender_info.transform_values do |value|
        invalid! unless value.is_a?(String) && value.encoding == Encoding::BINARY && value.bytesize <= 1 << 20
        value.dup.freeze
      end.freeze
      invalid! unless @attributes['info'].bytesize <= 8192
      super(identity, delegation)
      sender_info(@trust)
    rescue StandardError
      invalid!
    end

    def sender_info(root_key)
      invalid! unless root_key == @trust
      proof!(@der_pubkey, "\x0eic-sender-info".b + @attributes['info'], @attributes['sig'])
      @attributes
    rescue StandardError
      invalid!
    end

    private

    def verify_link(key, message, signature)
      return super unless key == @der_pubkey

      proof!(key, message, signature)
    end

    def proof!(key, message, signature)
      invalid! unless key.bytesize <= 4096 && signature.bytesize <= 1 << 20
      der = OpenSSL::ASN1.decode(key)
      algorithm, bits = der.value
      invalid! unless der.is_a?(OpenSSL::ASN1::Sequence) && der.value.size == 2 && der.to_der == key
      invalid! unless algorithm.to_der == OpenSSL::ASN1::Sequence.new([
        OpenSSL::ASN1::ObjectId.new('1.3.6.1.4.1.56387.1.2')
      ]).to_der
      invalid! unless bits.is_a?(OpenSSL::ASN1::BitString) && bits.unused_bits.zero?
      signer = @attributes.fetch('signer')
      invalid! unless signer.bytesize.between?(1, 29) && signer.end_with?("\x01".b)
      invalid! unless bits.value.start_with?([signer.bytesize].pack('C') + signer)
      seed = bits.value.byteslice(signer.bytesize + 1..)
      signed = Certification.decode(signature, max_items: 4096)
      tree = Certificate.tree(signed)
      Witness.validate(tree, 0)
      cert = Certification.decode(signed.value.fetch('certificate'), max_items: 16_384)
      Certification.new(@trust).certified_data!(cert, Principal.new(bytes: signer), Certificate.reconstruct(tree))
      if (link = Certificate.delegation(cert))
        parent = Certification.decode(link.fetch('certificate'), max_items: 16_384)
        status, kind = Certificate.lookup_result(['subnet', link.fetch('subnet_id'), 'type'], parent)
        invalid! unless status == :found && %w[application verified_application system].include?(kind)
      end
      path = ['sig', Digest::SHA256.digest(seed), Digest::SHA256.digest(message)]
      invalid! unless Certificate.lookup_result(path, signed) == [:found, ''.b]

      true
    end
  end
end
