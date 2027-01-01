# frozen_string_literal: true

module IcAgent
  # Asset streaming profile. Never let a response select an arbitrary method.
  class HttpGateway
    def initialize(agent, canister_id:)
      raise ArgumentError unless agent.instance_of?(Agent) && agent.verify_query_signatures?

      @reader = agent.send(:operation_copy)
      @reader.identity = Identity.anonymous
      @id = Principal.from_str(canister_id).to_str.freeze
      raise ArgumentError if @id == 'aaaaa-aa'

      t = Candid::BaseTypes
      headers = t.vec(t.tuple(t.text, t.text))
      @request = t.record('method' => t.text, 'url' => t.text, 'headers' => headers,
                          'body' => t.blob, 'certificate_version' => t.opt(t.nat16))
      @token = t.record('key' => t.text, 'content_encoding' => t.text, 'index' => t.nat, 'sha256' => t.opt(t.blob))
      @chunk = t.record('body' => t.blob, 'token' => t.opt(@token))
      callback = t.func([@token], [@chunk], ['query'])
      strategy = t.variant('Callback' => t.record('callback' => callback, 'token' => @token))
      @response = t.record('status_code' => t.nat16, 'headers' => headers, 'body' => t.blob,
                           'upgrade' => t.opt(t.bool), 'streaming_strategy' => t.opt(strategy))
    end

    def get(path, accept: nil, max_bytes: 2 << 20, max_calls: 32, timeout: 30)
      raise ArgumentError unless max_bytes.is_a?(Integer) && max_bytes.between?(1, 8 << 20)
      raise ArgumentError unless max_calls.is_a?(Integer) && max_calls.between?(1, 128)
      raise ArgumentError unless path.is_a?(String) && path.bytesize <= 1024
      raise ArgumentError unless timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout.positive?
      raise ArgumentError if accept && !(accept.is_a?(String) && accept.match?(%r{\A[a-z0-9.+-]+/[a-z0-9.+-]+\z}))

      url = path.dup.freeze
      media = accept&.dup&.freeze
      HttpCertification.request_profile(url, media)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      request = { 'url' => url, 'method' => 'GET', 'body' => ''.b, 'certificate_version' => [2],
                  'headers' => media ? [['Accept', media]] : [] }
      response = read('http_request', @request, request, @response, deadline)
      raise ProtocolError, 'Explicit HTTP upgrade required' if response.fetch('upgrade').first

      body = response.fetch('body').b
      raise ProtocolError, 'Body too large' if body.bytesize > max_bytes

      strategy = response.fetch('streaming_strategy').first
      collect(body, strategy.fetch('Callback'), max_calls, max_bytes, deadline) if strategy
      result = HttpCertification.verify_get(path: url, accept: media, status: response.fetch('status_code'),
                                   headers: response.fetch('headers'), body: body, canister_id: @id,
                                   root_key: @reader.root_key, delegation_age: @reader.send(:delegation_age))
      raise TimeoutError if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      result
    end

    private

    def collect(body, stream, calls, limit, deadline)
      name = 'http_request_streaming_callback'
      raise ProtocolError, 'Invalid callback' unless stream.fetch('callback') == [@id, name]

      token = stream.fetch('token')
      seen = {}
      while token
        raise ProtocolError, 'Streaming limit' if seen.size >= calls - 1 || seen.key?(token)
        seen[token] = true
        reply = read(name, @token, token, @chunk, deadline)
        chunk = reply.fetch('body')
        raise ProtocolError, 'Body too large' if chunk.bytesize > limit - body.bytesize

        body << chunk
        token = reply.fetch('token').first
      end
    end

    def read(name, type, input, output, deadline)
      bytes = Candid.encode_bytes([{ type: type, value: input }])
      raise ProtocolError, 'Request too large' if bytes.bytesize > 65_536
      remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      raise TimeoutError unless remaining.positive?

      reply = @reader.query_bytes(@id, name, bytes, timeout: remaining)
      Candid.decode_bytes(reply, [output], exact_arity: true).first.fetch('value')
    end
  end
end

module IcAgent
  class HttpGateway
    # Validate the complete bounded download before the first IO write.
    def download_to(path, io:, storage: :memory, **limits)
      raise ArgumentError unless io.respond_to?(:write) && %i[memory tempfile].include?(storage)

      if storage == :tempfile
        require 'tempfile'
        return Tempfile.create(anonymous: true, binmode: true) do |file|
          size = verify_site(path, file, **limits)
          file.rewind
          copied = copy_verified(file, io, size)
          raise IOError, 'Incomplete source read' unless copied == size

          copied
        end
      end

      bytes = download_site(path, **limits)
      written = io.write(bytes)
      raise IOError, 'Incomplete destination write' unless written == bytes.bytesize

      written
    end

    # Publish the verified file in the same filesystem. Never overwrite by default.
    def download_file(path, destination:, overwrite: false, **limits)
      raise ArgumentError unless overwrite.equal?(true) || overwrite.equal?(false)

      require 'tempfile'
      target = File.expand_path(destination)
      Tempfile.create('ic-site', File.dirname(target), binmode: true) do |file|
        size = verify_site(path, file, **limits)
        raise VerificationError unless File.identical?(file, file.path)
        overwrite ? File.rename(file.path, target) : File.link(file.path, target)
        size
      end
    end

    # Explicit certified-assets v1.1 identity encoding. No retry via get.
    def download_site(path, **limits)
      data = ''.b
      verify_site(path, data, **limits)
      data.freeze
    end

    private

    def verify_staging(file, size, digest)
      file.fsync
      file.rewind
      hash = Digest::SHA256.new
      buffer = String.new(encoding: Encoding::BINARY)
      remaining = size
      while remaining.positive?
        chunk = file.read([remaining, 64 * 1024].min, buffer)
        raise VerificationError unless chunk

        hash.update(chunk)
        remaining -= chunk.bytesize
      end
      raise VerificationError unless file.eof? && hash.hexdigest == digest
    end

    def copy_verified(file, io, size)
      return IO.copy_stream(file, io, size) if io.instance_of?(File)

      copied = 0
      while copied < size && (chunk = file.read([size - copied, 64 * 1024].min))
        raise IOError, 'Incomplete destination write' unless io.write(chunk) == chunk.bytesize

        copied += chunk.bytesize
      end
      copied
    end

    def verify_site(path, sink, max_bytes: 8 << 20, max_calls: 32, timeout: 30)
      raise ArgumentError unless path.is_a?(String) && path.bytesize.between?(1, 1024)
      path = path.dup.freeze
      raise ArgumentError unless path.match?(%r{\A/(?:[a-zA-Z0-9_.-]+/)*[a-zA-Z0-9_.-]*\z})
      raise ArgumentError if path.split('/').intersect?(%w[. ..])
      raise ArgumentError unless max_bytes.is_a?(Integer) && max_bytes.between?(1, 64 << 20)
      raise ArgumentError unless max_calls.is_a?(Integer) && max_calls.between?(1, 128)
      raise ArgumentError unless timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout.positive?

      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      hasher = Digest::SHA256.new
      offset = 0
      representation = nil
      max_calls.times do
        headers = offset.zero? ? [] : [['Range', "bytes=#{offset}-"]]
        request = { 'method' => 'GET', 'url' => path, 'body' => ''.b, 'headers' => headers, 'certificate_version' => [2] }
        reply = read('http_request', @request, request, @response, deadline)
        raise ProtocolError unless reply.fetch('streaming_strategy').empty? && !reply.fetch('upgrade').first
        body = reply.fetch('body')
        raise ProtocolError if body.bytesize > max_bytes - offset

        digest, type, range = HttpCertification.send(:site_chunk, path, reply, @id, @reader.root_key, @reader.send(:delegation_age))
        total = body.bytesize
        if range
          match = range.match(/\Abytes ([0-9]{1,12})-([0-9]{1,12})\/([0-9]{1,12})\z/)
          raise VerificationError unless match && !body.empty?
          first, last, total = match.captures.map(&:to_i)
          raise VerificationError unless first == offset && last == offset + body.bytesize - 1 && last < total && total <= max_bytes
        elsif offset.positive?
          raise VerificationError
        end
        representation ||= [digest, type, total]
        raise VerificationError unless representation == [digest, type, total]

        if sink.is_a?(String)
          sink << body
        else
          raise IOError, 'Incomplete temporary write' unless sink.write(body) == body.bytesize
        end
        hasher.update(body)
        offset += body.bytesize
        next unless offset == total
        raise VerificationError unless hasher.hexdigest == digest
        verify_staging(sink, offset, digest) unless sink.is_a?(String)
        raise TimeoutError if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        return offset
      end
      raise ProtocolError, 'Site call budget exceeded'
    end
  end
end
