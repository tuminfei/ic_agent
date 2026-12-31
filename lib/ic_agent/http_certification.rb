# frozen_string_literal: true

require 'base64'

module IcAgent
  # Experimental GET profiles. Only a fully revealed single path may use a wildcard.
  module HttpCertification
    EXPRESSION = 'default_certification(ValidationArgs{certification:Certification{' \
                 'request_certification:RequestCertification{certified_request_headers:[],certified_query_parameters:[]},' \
                 'response_certification:ResponseCertification{certified_response_headers:ResponseHeaderList{headers:["Content-Type"]}}}})'
    LOCALIZED = EXPRESSION.sub('headers:[]', 'headers:["Accept"]').sub('parameters:[]', 'parameters:["lang"]').freeze
    private_constant :LOCALIZED
    Result = Data.define(:status, :content_type, :body)
    module_function

    def request_profile(path, accept)
      raise ArgumentError unless path.is_a?(String) && path.bytesize <= 1024

      resource, separator, query = path.partition('?')
      request_fields = { ':ic-cert-method' => 'GET' }
      expression = EXPRESSION
      if accept || !separator.empty?
        raise ArgumentError unless accept.is_a?(String) && accept.match?(%r{\A[a-z0-9.+-]+/[a-z0-9.+-]+\z})
        raise ArgumentError unless query.match?(/\Alang=[A-Za-z0-9_-]{1,32}\z/)

        request_fields.merge!('accept' => accept, ':ic-cert-query' => query)
        expression = LOCALIZED
      end
      path = resource
      raise ArgumentError unless path.is_a?(String) && path.bytesize <= 1024 && path.match?(%r{\A/[a-zA-Z0-9_.-]+(?:/[a-zA-Z0-9_.-]+)*\z})
      segments = path.split('/').drop(1)
      raise ArgumentError if segments.size > 32 || segments.intersect?(%w[. ..])
      [segments, request_fields, expression]
    end

    def verify_get(path:, status:, headers:, body:, canister_id:, accept: nil, root_key: IcAgent::IC_ROOT_KEY)
      segments, request_fields, expression = request_profile(path, accept)
      raise ArgumentError unless status.is_a?(Integer) && status.between?(100, 599)
      raise ArgumentError unless body.is_a?(String) && body.bytesize <= 8 * 1024 * 1024

      bytes = body.b.freeze
      fields = unique_headers(headers)
      type = fields.fetch('content-type')
      raise VerificationError unless fields.fetch('ic-certificateexpression') == expression

      proof = fields.fetch('ic-certificate').match(/\Acertificate=:([\w+\/=]+):, tree=:([\w+\/=]+):, expr_path=:([\w+\/=]+):, version=2\z/)
      raise VerificationError unless proof

      cert, tree, expression_path = proof.captures.map { |value| Base64.strict_decode64(value) }
      route = ['http_expr', *segments, '<$>']
      requested = tagged(expression_path)
      fallback = requested == ['http_expr', '<*>']
      raise VerificationError unless requested == route || fallback

      request = digest(Utils.representation_hash(request_fields) + digest(''))
      response = Utils.representation_hash(':ic-cert-status' => status, 'content-type' => type,
                                           'ic-certificateexpression' => expression)
      labels = requested + [digest(expression), request, digest(response + digest(bytes))]
      witness = tagged(tree)
      if fallback
        # No hidden sibling may contain a more specific path.
        raise VerificationError unless labels.reverse_each.reduce([3, ''.b]) { |t, l| [2, l.b, t] } == witness
      end
      check_path(witness, labels)
      Certification.new(root_key).certified_data!(Certification.decode(cert, max_items: 16_384),
                                                 canister_id, Certificate.reconstruct(witness))
      Result.new(status, type, bytes)
    rescue StandardError
      raise VerificationError, 'Unsupported or invalid HTTP V2 proof', cause: nil
    end

    def unique_headers(headers)
      raise VerificationError unless headers.size.between?(3, 64)

      headers.each_with_object({}) do |(name, value), out|
        raise VerificationError unless name.is_a?(String) && name.ascii_only? && value.is_a?(String) && value.bytesize <= 131_072
        key = name.downcase
        raise VerificationError if out.key?(key) || value.match?(/[\r\n\0]/)

        out[key] = value.dup.freeze
      end
    end

    def digest(bytes)
      Digest::SHA256.digest(bytes)
    end

    def tagged(bytes)
      item = CBOR.decode(bytes, max_items: 4096)
      raise VerificationError unless item.is_a?(CBOR::Tagged) && item.tag == 55_799

      item.value
    end

    # Only a single revealed path with optional pruned siblings is supported.
    def check_path(tree, labels)
      loop do
        case tree
        in [1, [4, String => hash], child]
          raise VerificationError unless hash.encoding == Encoding::BINARY && hash.bytesize == 32
          tree = child
        in [1, child, [4, String => hash]]
          raise VerificationError unless hash.encoding == Encoding::BINARY && hash.bytesize == 32
          tree = child
        in [2, String => label, child]
          raise VerificationError unless label.encoding == Encoding::BINARY && label == labels.shift
          tree = child
        in [3, String => leaf]
          raise VerificationError unless labels.empty? && leaf.empty? && leaf.encoding == Encoding::BINARY
          return
        else raise VerificationError
        end
      end
    end
    private_class_method :unique_headers, :digest, :tagged, :check_path
  end
end
