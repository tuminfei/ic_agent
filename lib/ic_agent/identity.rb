require 'digest'
require 'json'
require 'ecdsa'
require 'openssl'
require 'ed25519'
require 'rbsecp256k1'
require_relative 'signing'
require_relative 'delegate_identity'

module IcAgent
  class Identity
    attr_reader :privkey, :pubkey, :der_pubkey, :sk, :vk, :key_type

    # Initializes a new instance of the Identity class.
    #
    # Parameters:
    # - privkey: The private key of the identity in hexadecimal format. Defaults to an empty string.
    # - type: The key type of the identity. Defaults to 'ed25519'.
    # - anonymous: A flag indicating whether the identity is anonymous. Defaults to false.
    def initialize(privkey = '', type = 'ed25519', anonymous = false)
      unless anonymous || (privkey.is_a?(String) && (privkey.empty? || privkey.match?(/\A[0-9a-fA-F]{64}\z/)))
        raise ArgumentError, 'Expected a 32-byte hexadecimal key'
      end
      privkey = [privkey].pack('H*') unless anonymous
      @anonymous = anonymous
      if @anonymous
        return
      end
      @key_type = type
      if type == 'p256'
        initialize_p256(privkey)
      elsif type == 'secp256k1'
        data = privkey.length > 0 ? privkey : Secp256k1::Context.create.generate_key_pair.private_key.data
        @sk = Secp256k1::PrivateKey.from_data(data)
        @privkey = @sk.data.unpack1('H*')
        context = Secp256k1::Context.create
        @vk = context.key_pair_from_private_key(data)
        @pubkey = @vk.public_key.uncompressed.unpack1('H*')
        @der_pubkey = ["#{IcAgent::IC_PUBKEY_SECP_DER_HERD}#{@pubkey}"].pack('H*')
      elsif type == 'ed25519'
        @sk = privkey.length > 0 ? Ed25519::SigningKey.new(privkey) : Ed25519::SigningKey.generate
        @privkey = @sk.keypair.unpack1('H*')[0..63]
        @vk = @sk.verify_key
        @pubkey = @vk.to_bytes.unpack1('H*')
        @der_pubkey = ["#{IcAgent::IC_PUBKEY_ED_DER_HEAD}#{@vk.to_bytes.unpack1('H*')}"].pack('H*')
      else
        raise 'unsupported identity type'
      end
    end

    # Creates a new Identity instance from a seed phrase (mnemonic).
    #
    # Parameters:
    # - mnemonic: The seed phrase (mnemonic) used to generate the identity.
    #
    # Returns: The Identity instance.
    def self.from_seed(mnemonic)
      # Preserve the legacy raw input and empty passphrase exactly.
      seed = OpenSSL::KDF.pbkdf2_hmac(mnemonic, salt: 'mnemonic', iterations: 2048,
                                      length: 64, hash: 'SHA512')
      Identity.new(seed.byteslice(0, 32).unpack1('H*'), 'ed25519')
    end

    # Returns the sender Principal associated with the Identity.
    #
    # Returns: The sender Principal.
    def sender
      if @anonymous
        IcAgent::Principal.anonymous
      else
        IcAgent::Principal.self_authenticating(@der_pubkey)
      end
    end

    # Signs a message using the Identity.
    #
    # Parameters:
    # - msg: The message to sign.
    #
    # Returns: An array containing the DER-encoded public key and the signature.
    def sign(msg)
      if @anonymous
        [nil, nil]
      elsif @key_type == 'ed25519'
        sig = @sk.sign(msg)
        [@der_pubkey, sig]
      elsif @key_type == 'p256'
        pair = OpenSSL::ASN1.decode(@sk.sign('SHA256', msg)).value
        signature = pair.map { |integer| integer.value.to_s(2).rjust(32, "\x00".b) }.join
        [@der_pubkey, signature]
      elsif @key_type == 'secp256k1'
        context = Secp256k1::Context.create
        sig = context.sign(@sk, Digest::SHA256.digest(msg)).compact
        [@der_pubkey, sig]
      end
    end

    # Verifies a message signature using the Identity.
    #
    # Parameters:
    # - msg: The message to verify.
    # - sig: The signature to verify.
    #
    # Returns: `true` if the signature is valid, otherwise `false`.
    def verify(msg, sig)
      !@anonymous && Signing.verify(@der_pubkey, msg, sig)
    end

    def self.anonymous
      new('', 'ed25519', true)
    end

    def self.from_pem(pem, password: '')
      key = OpenSSL::PKey.read(pem, password)
      if key.is_a?(OpenSSL::PKey::EC) && key.group.curve_name == 'secp256k1' && key.private?
        new(key.private_key.to_s(16).rjust(64, '0'), 'secp256k1')
      elsif key.is_a?(OpenSSL::PKey::EC) && key.group.curve_name == 'prime256v1' && key.private? && key.check_key
        new(key.private_key.to_s(16).rjust(64, '0'), 'p256')
      elsif key.oid == 'ED25519'
        inner = OpenSSL::ASN1.decode(key.private_to_der).value.fetch(2).value
        new(OpenSSL::ASN1.decode(inner).value.unpack1('H*'))
      else
        raise ArgumentError
      end
    rescue StandardError
      raise ArgumentError, 'Invalid or unsupported private key', cause: nil
    end

    # PKCS#8 for all supported curves. Never place private material in inspection output.
    def to_pem
      raise ArgumentError, 'Anonymous identity has no private key' if @anonymous

      return @sk.private_to_pem if @key_type == 'p256'

      asn = OpenSSL::ASN1
      if @key_type == 'ed25519'
        algorithm = asn.Sequence([asn.ObjectId('ED25519')])
        key = asn.Sequence([asn.Integer(0), algorithm, asn.OctetString(asn.OctetString(@sk.to_bytes).to_der)])
      else
        curve = OpenSSL::ASN1::ASN1Data.new([asn.ObjectId('secp256k1')], 0, :CONTEXT_SPECIFIC)
        key = asn.Sequence([asn.Integer(1), asn.OctetString(@sk.data), curve])
      end
      OpenSSL::PKey.read(key.to_der).private_to_pem
    end

    def to_s
      "#<IcAgent::Identity #{@key_type || 'anonymous'}>"
    end
    alias inspect to_s

    private

    def initialize_p256(bytes)
      @sk = if bytes.empty?
              OpenSSL::PKey::EC.generate('prime256v1')
            else
              asn = OpenSSL::ASN1
              curve = asn::ASN1Data.new([asn.ObjectId('prime256v1')], 0, :CONTEXT_SPECIFIC)
              OpenSSL::PKey.read(asn.Sequence([asn.Integer(1), asn.OctetString(bytes), curve]).to_der)
            end
      raise ArgumentError unless @sk.check_key

      @key_type = 'p256'.freeze
      @privkey = @sk.private_key.to_s(16).rjust(64, '0').downcase.freeze
      @der_pubkey = @sk.public_to_der.b.freeze
      @vk = OpenSSL::PKey.read(@der_pubkey)
      @pubkey = @vk.public_key.to_octet_string(:uncompressed).unpack1('H*').freeze
    rescue OpenSSL::OpenSSLError, ArgumentError
      raise ArgumentError, 'Invalid P-256 private key', cause: nil
    end
  end
end
