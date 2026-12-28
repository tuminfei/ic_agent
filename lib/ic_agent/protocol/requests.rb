# frozen_string_literal: true

module IcAgent
  module Protocol
    module Requests
      private

      def signed_call(kind, canister_id, method_name, arg, effective_id)
        target = canister_id.is_a?(String) ? Principal.from_str(canister_id).bytes : canister_id.bytes
        Route.validate!(effective_id, target, method_name, kind)
        request = {
          'request_type' => kind.to_s,
          'sender' => @identity.sender.bytes,
          'canister_id' => target,
          'method_name' => method_name,
          'arg' => [arg].pack('H*'),
          'ingress_expiry' => get_expiry_date
        }
        Request.sign_request(request, @identity)
      end

      def signed_state(canister_id, paths)
        req = {
          'request_type' => 'read_state',
          'sender' => @identity.sender.bytes,
          'paths' => paths.map { |path| path.map(&:b) },
          'ingress_expiry' => get_expiry_date
        }
        Request.sign_request(req, @identity, effective_id: canister_id)
      end
    end
  end
end
