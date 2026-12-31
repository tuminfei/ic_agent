# frozen_string_literal: true

require 'base64'

module IcAgent
  # Experimental subset: exact GET, empty request body, no request headers
  # or query parameters. Return only the certified projections.
  module HttpCertification
    EXPRESSION = 'default_certification(ValidationArgs{certification:Certification{' \
                 'request_certification:RequestCertification{certified_request_headers:[],certified_query_parameters:[]},' \
                 'response_certification:ResponseCertification{certified_response_headers:ResponseHeaderList{headers:["Content-Type"]}}}})'
    Result = Data.define(:status, :content_type, :body)
    module_function

    def verify_get(path:, status:, headers:, body:, canister_id:, root_key: IcAgent::IC_ROOT_KEY)
      raise ArgumentError unless path.is_a?(String) && path.bytesize <= 1024 && path.match?(%r{\A/[a-zA-Z0-9_.-]+(?:/[a-zA-Z0-9_.-]+)*\z})
      segments = path.split('/').drop(1)
      raise ArgumentError if segments.size > 32 || segments.intersect?(%w[. ..])
      raise ArgumentError unless status.is_a?(Integer) && status.between?(100, 599)
      raise ArgumentError unless body.is_a?(String) && body.bytesize <= 8 * 1024 * 1024

      bytes = body.b.freeze
      fields = unique_headers(headers)
      type = fields.fetch('content-type')
      raise VerificationError unless fields.fetch('ic-certificateexpression') == EXPRESSION

      proof = fields.fetch('ic-certificate').match(/\Acertificate=:([\w+\/=]+):, tree=:([\w+\/=]+):, expr_path=:([\w+\/=]+):, version=2\z/)
      raise VerificationError unless proof

      cert, tree, expression_path = proof.captures.map { |value| Base64.strict_decode64(value) }
      route = ['http_expr', *segments, '<$>']
      raise VerificationError unless tagged(expression_path) == route

      request = digest(Utils.representation_hash(':ic-cert-method' => 'GET') + digest(''))
      response = Utils.representation_hash(':ic-cert-status' => status, 'content-type' => type,
                                           'ic-certificateexpression' => EXPRESSION)
      labels = route + [digest(EXPRESSION), request, digest(response + digest(bytes))]
      witness = tagged(tree)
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
