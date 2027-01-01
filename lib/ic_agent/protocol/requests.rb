# frozen_string_literal: true

module IcAgent
  module Protocol
    module Requests
      private

      def snapshot_target(target)
        case target
        when String then target.dup.freeze
        when Principal then Principal.new(bytes: target.bytes.dup.freeze).freeze
        when Subnet then Subnet.new(snapshot_target(target.id))
        else target
        end
      end

      def signed_call(kind, canister_id, method_name, arg, effective_id)
        target = canister_id.is_a?(String) ? Principal.from_str(canister_id).bytes : canister_id.bytes
        Route.validate!(effective_id, target, method_name, kind)
        request = {
          'request_type' => kind.to_s,
          'sender' => @identity.sender.bytes,
          'canister_id' => target,
          'method_name' => method_name,
          'arg' => (@binary_call || @binary_input) ? arg.b.freeze : [arg].pack('H*'),
          'ingress_expiry' => get_expiry_date
        }
        request['nonce'] = update_nonce if kind == :call && !@nonce_factory.nil?
        if @observer
          Instrumentation.measure(@observer, :sign) { Request.sign_request(request, signing_identity, root_key: @root_key) }
        else
          Request.sign_request(request, signing_identity, root_key: @root_key)
        end
      end

      def update_nonce
        nonce = begin
          @nonce_factory.call
        rescue StandardError
          raise ArgumentError, 'Nonce factory failed', cause: nil
        end
        unless nonce.is_a?(String) && nonce.encoding == Encoding::BINARY && nonce.bytesize.between?(1, 32)
          raise ArgumentError, 'Expected 1..32 binary nonce bytes'
        end

        nonce.dup.freeze
      end

      def signed_state(canister_id, paths)
        req = {
          'request_type' => 'read_state',
          'sender' => @identity.sender.bytes,
          'paths' => paths.map { |path| path.map(&:b) },
          'ingress_expiry' => get_expiry_date
        }
        if @observer
          Instrumentation.measure(@observer, :sign) { Request.sign_request(req, signing_identity, effective_id: canister_id, root_key: @root_key) }
        else
          Request.sign_request(req, signing_identity, effective_id: canister_id, root_key: @root_key)
        end
      end
    end
  end
end
