# frozen_string_literal: true

require 'bls'
require_relative 'native_bls'
require_relative 'certificate'
require_relative 'signing'

module IcAgent
  module Witness
    module_function

    def validate(tree, depth)
      raise VerificationError, 'Tree too deep' if depth > 48

      case tree
      in [0] then nil
      in [1, left, right]
        validate(left, depth + 1)
        validate(right, depth + 1)
      in [2, String => label, child] if label.encoding == Encoding::BINARY
        validate(child, depth + 1)
      in [3, String => bytes] if bytes.encoding == Encoding::BINARY then nil
      in [4, String => bytes] if bytes.encoding == Encoding::BINARY && bytes.bytesize == 32 then nil
      else raise VerificationError, 'Malformed tree'
      end
    end
  end
  private_constant :Witness

  class Certification
    NS = 1_000_000_000
    MAX_AGE = 300 * NS
    DELEGATION_AGE = 14 * 86_400 * NS
    FUTURE_SKEW = 60 * NS

    def initialize(root_key, native_bls: nil, delegation_age: DELEGATION_AGE / NS, clock: -> { Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond) })
      raise ArgumentError, 'Invalid native verifier' unless native_bls.nil? || native_bls.instance_of?(NativeBLS)

      raise ArgumentError unless delegation_age.is_a?(Integer) && delegation_age.between?(1, DELEGATION_AGE / NS)

      @delegation_age = delegation_age * NS
      @native_bls = native_bls
      @root = root_key.b.freeze
      @clock = clock
    end

    def verify!(cert, effective_id)
      target = effective_id.is_a?(Subnet) ? effective_id.id : effective_id
      target = Principal.from_str(target) if target.is_a?(String)
      delegation = Certificate.delegation(cert)
      if delegation
        parent = self.class.decode(delegation.fetch('certificate'))
        raise VerificationError, 'Nested delegation' if Certificate.delegation(parent)

        verify_tree!(parent, @root, @delegation_age)
        subnet = delegation.fetch('subnet_id')
        if effective_id.is_a?(Subnet)
          raise VerificationError, 'Wrong delegated subnet' unless subnet == target.bytes
        else
          authorize!(parent, subnet, target.bytes)
        end
        key = fetch(parent, ['subnet', subnet, 'public_key'])
      else
        if effective_id.is_a?(Subnet) && target.bytes != root_subnet
          raise VerificationError, 'Wrong root subnet'
        end
        key = @root
      end
      verify_tree!(cert, key, MAX_AGE)
      true
    rescue VerificationError
      raise
    rescue StandardError => e
      raise VerificationError.new('Invalid certificate', cause_class: e.class), cause: nil
    end

    def self.decode(bytes, max_items: nil)
      item = CBOR.decode(bytes, max_items: max_items)
      item = CBOR::Tagged.new(55_799, item) if item.is_a?(Hash)
      unless item.is_a?(CBOR::Tagged) && item.tag == 55_799 && item.value.is_a?(Hash)
        raise VerificationError, 'Malformed certificate'
      end
      item
    end

    def certified_data!(cert, canister, expected)
      verify!(cert, canister)
      id = canister.is_a?(String) ? Principal.from_str(canister) : canister
      unless fetch(cert, ['canister', id.bytes, 'certified_data']) == expected
        raise VerificationError, 'Certified data mismatch'
      end

      true
    end

    # The caller supplies a certificate already verified for this effective ID.
    def verify_query!(response, request_id, cert, effective_id)
      verify!(cert, effective_id)
      subnet = Certificate.delegation(cert)&.fetch('subnet_id') || root_subnet
      signatures = response.fetch('signatures')
      unless signatures.is_a?(Array) && signatures.size == 1
        raise VerificationError, 'Expected one node signature'
      end

      sig = signatures.first
      key = fetch(cert, ['subnet', subnet, 'node', sig.fetch('identity'), 'public_key'])
      ts = sig.fetch('timestamp')
      check_time!(ts, MAX_AGE)
      fields = response.slice('status', 'reply', 'reject_code', 'reject_message', 'error_code')
      fields.merge!('timestamp' => ts, 'request_id' => request_id)
      bytes = "\x0Bic-response".b + Utils.to_request_id(fields)
      raise VerificationError, 'Query signature mismatch' unless Signing.verify(key, bytes, sig.fetch('signature'))

      true
    rescue VerificationError
      raise
    rescue StandardError => e
      raise VerificationError.new('Invalid query proof', cause_class: e.class), cause: nil
    end

    def extract_der(der)
      prefix = [BLS_DER_PREFIX].pack('H*')
      unless der.bytesize == prefix.bytesize + BLS_KEY_LENGTH && der.start_with?(prefix)
        raise VerificationError, 'Invalid BLS public key'
      end

      der.byteslice(prefix.bytesize..)
    end

    private

    def root_subnet
      OpenSSL::Digest::SHA224.digest(@root) + "\x02".b
    end

    def check_time!(timestamp, max_age)
      now = @clock.call
      unless timestamp.is_a?(Integer) && timestamp.between?(now - max_age, now + FUTURE_SKEW)
        raise VerificationError, 'Certificate or signature outside time window'
      end
    end

    def verify_tree!(cert, der, age)
      sig = Certificate.signature(cert)
      raise VerificationError, 'Invalid signature length' unless sig.bytesize == 48

      pub = extract_der(der)
      digest = Certificate.reconstruct(Certificate.tree(cert))
      valid = @native_bls ? @native_bls.verify(sig, pub, digest) : ruby_verify(sig, pub, digest)
      raise VerificationError, 'Invalid state signature' unless valid

      time = fetch(cert, ['time'])
      raise VerificationError, 'Invalid time' unless time.bytesize.between?(1, 10)

      value = LEB128.decode_unsigned(StringIO.new(time))
      raise VerificationError, 'Invalid time encoding' unless LEB128.encode_unsigned(value).string.b == time.b

      check_time!(value, age)
    end

    def ruby_verify(sig, pub, digest)
      key = BLS::PointG2.from_hex(pub.unpack1('H*'))
      signature = BLS::PointG1.from_hex(sig.unpack1('H*'))
      if key == BLS::PointG2::ZERO || signature == BLS::PointG1::ZERO ||
         key.to_hex(compressed: true) != pub.unpack1('H*') || signature.to_hex(compressed: true) != sig.unpack1('H*')
        raise VerificationError, 'Invalid BLS encoding'
      end
      message = IC_STATE_ROOT_DOMAIN_SEPARATOR + digest.unpack1('H*')
      BLS.verify(signature, message, key)
    end

    def fetch(cert, path)
      Certificate.lookup(path, cert) || raise(VerificationError, 'Missing certified path')
    end

    def authorize!(parent, subnet, target)
      node = Certificate.subtree(['canister_ranges', subnet], Certificate.tree(parent))
      if node
        labels = Certificate.flatten_forks(node).filter_map { |item| item[1] if item[0] == NodeId::LABELED }
        label = labels.select { |candidate| candidate <= target }.max
        raise VerificationError, 'Missing range shard' unless label

        encoded = fetch(parent, ['canister_ranges', subnet, label])
      else
        encoded = fetch(parent, ['subnet', subnet, 'canister_ranges'])
      end
      ranges = CBOR.decode(encoded)
      ranges = ranges.value if ranges.is_a?(CBOR::Tagged) && ranges.tag == 55_799
      unless ranges.is_a?(Array) && ranges.any? { |lo, hi| lo.is_a?(String) && hi.is_a?(String) && target.between?(lo, hi) }
        raise VerificationError, 'Canister outside delegated ranges'
      end
    end
  end
end
