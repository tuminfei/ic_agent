# frozen_string_literal: true

module IcAgent
  # A read_state envelope carries the delegation but no sender attributes.
  class CanisterDelegation < DelegateIdentity
    def initialize(identity, delegation, root_key:, delegation_age: 14 * 86_400)
      @delegation_age = delegation_age
      @trust = root_key.b.freeze
      super(identity, delegation)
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
      length = bits.value.getbyte(0)
      invalid! unless length && length.between?(1, 29) && bits.value.bytesize > length
      signer = bits.value.byteslice(1, length)
      invalid! if @attributes && signer != @attributes.fetch('signer')
      invalid! unless signer.bytesize.between?(1, 29) && signer.end_with?("\x01".b)
      seed = bits.value.byteslice(signer.bytesize + 1..)
      signed = Certification.decode(signature, max_items: 4096)
      tree = Certificate.tree(signed)
      Witness.validate(tree, 0)
      cert = Certification.decode(signed.value.fetch('certificate'), max_items: 16_384)
      Certification.new(@trust, delegation_age: @delegation_age).certified_data!(cert, Principal.new(bytes: signer), Certificate.reconstruct(tree))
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
  private_constant :CanisterDelegation

  # Experimental. Only the first delegation may use a canister key.
  class CertifiedIdentity < CanisterDelegation
    def initialize(identity, delegation, sender_info:, root_key: IcAgent::IC_ROOT_KEY, delegation_age: 14 * 86_400)
      invalid! unless sender_info.is_a?(Hash) && sender_info.keys.sort == %w[info sig signer]
      @attributes = sender_info.transform_values do |value|
        invalid! unless value.is_a?(String) && value.encoding == Encoding::BINARY && value.bytesize <= 1 << 20
        value.dup.freeze
      end.freeze
      invalid! unless @attributes['info'].bytesize <= 8192
      super(identity, delegation, root_key: root_key, delegation_age: delegation_age)
      check_expiration!
      verify_attributes!
    rescue StandardError
      invalid!
    end

    def sender_info(root_key)
      check_root!(root_key)
      verify_delegation!
      verify_attributes!
    end

    def check_root!(root_key)
      invalid! unless root_key == @trust
    end

    def sign(msg, target: nil, request_type: nil)
      verify_delegation!
      super
    end

    private

    # Keep a shared identity immutable. A caller can tighten its policy only.
    def with_delegation_age(age)
      return self if age >= @delegation_age

      copy = dup
      copy.instance_variable_set(:@delegation_age, age)
      copy.freeze
    end

    def verify_attributes!
      proof!(@der_pubkey, "\x0eic-sender-info".b + @attributes['info'], @attributes['sig'])
      @attributes
    rescue StandardError
      invalid!
    end

    def check_expiration!
      now = @clock.call
      invalid! unless @delegations.all? { |link| link.fetch('delegation').fetch('expiration') > now }
    end

    def verify_delegation!
      check_expiration!
      # A fresh attribute proof cannot extend the first delegation proof.
      link = @delegations.first
      payload = "\x1Aic-request-auth-delegation".b + Utils.to_request_id(link.fetch('delegation'))
      proof!(@der_pubkey, payload, link.fetch('signature'))
    end
  end
end
