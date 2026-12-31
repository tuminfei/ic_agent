# frozen_string_literal: true

module IcAgent
  module Protocol
    module Responses
      private

      def query_result(response, req_id, return_type)
        case response['status']
        when 'replied'
          reply = response['reply']
          raise ProtocolError, 'Missing query reply' unless reply.is_a?(Hash)

          decode_reply(reply['arg'], return_type)
        when 'rejected'
          raise RejectError.new(request_id: req_id, reject_code: response['reject_code'],
                                reject_message: response['reject_message'], error_code: response['error_code'])
        else
          raise ProtocolError, 'Invalid query status'
        end
      end

      def terminal_field(cert, id, field)
        proof, value = Certificate.lookup_result(['request_status', id, field], cert)
        raise VerificationError.new('Incomplete terminal proof', request_id: id) if proof == :unknown

        value
      end

      def terminal_result(status, cert, id)
        case status
        when 'replied'
          reply = terminal_field(cert, id, 'reply')
          raise ProtocolError.new('Missing reply', request_id: id) unless reply.is_a?(String)

          [status, reply]
        when 'rejected'
          message = terminal_field(cert, id, 'reject_message')
          code = terminal_field(cert, id, 'reject_code')
          unless message.is_a?(String) && code.is_a?(String) && code.bytesize.between?(1, 10) && code.getbyte(-1) < 128
            raise ProtocolError.new('Invalid rejection evidence', request_id: id)
          end

          terminal = [status, message, LEB128.decode_unsigned(StringIO.new(code))]
          proof, error_code = Certificate.lookup_result(['request_status', id, 'error_code'], cert)
          terminal << error_code if proof == :found
          terminal
        when 'done' then [status, nil]
        else raise ProtocolError.new('Missing certified terminal status', request_id: id)
        end
      end

      def synchronous_result(response, effective_id, id)
        return nil if response.nil? || (response.status == 202 && response.body.empty?)
        raise ProtocolError, 'Unexpected synchronous status' unless response.status == 200

        body = tagged_map(decode_cbor(response.body))
        case body['status']
        when 'non_replicated_rejection'
          code = body['reject_code']
          message = body['reject_message']
          unless code.is_a?(Integer) && code.positive? && message.is_a?(String) && message.encoding == Encoding::UTF_8
            raise ProtocolError, 'Invalid non-replicated rejection'
          end

          raise RejectError.new(request_id: id, reject_message: body['reject_message'],
                                reject_code: body['reject_code'], source: :non_replicated, error_code: body['error_code'])
        when 'replied'
          encoded = body['certificate']
          raise ProtocolError, 'Missing update certificate' unless encoded.is_a?(String)

          cert = Certification.decode(encoded)
          verify_certificate(cert, effective_id)
          status = Certificate.lookup(['request_status', id, 'status'], cert)
          terminal_result(status, cert, id)
        else
          raise ProtocolError, 'Invalid synchronous response'
        end
      rescue CBOR::MalformedFormatError => e
        raise DecodeError.new('Malformed update certificate', cause_class: e.class), cause: nil
      end

      def decode_cbor(bytes, max_items: nil)
        raise ProtocolError, 'Expected CBOR bytes' unless bytes.is_a?(String)

        CBOR.decode(bytes, max_items: max_items)
      rescue CBOR::MalformedFormatError => e
        raise DecodeError.new('Invalid CBOR response', cause_class: e.class), cause: nil
      end

      def tagged_map(value)
        unless value.is_a?(CBOR::Tagged) && value.value.is_a?(Hash)
          raise ProtocolError, 'Expected a tagged response map'
        end

        value.value
      end

      def decode_reply(bytes, return_type)
        raise ProtocolError, 'Missing reply bytes' unless bytes.is_a?(String)
        return bytes.b if @binary_call
        return bytes unless bytes.start_with?('DIDL')

        begin
          Candid.decode_bytes(bytes, return_type)
        rescue StandardError => e
          raise DecodeError.new('Invalid Candid reply', cause_class: e.class), cause: nil
        end
      end
    end
  end
end
