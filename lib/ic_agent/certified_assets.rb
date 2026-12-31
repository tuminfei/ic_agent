# frozen_string_literal: true

require 'find'

module IcAgent
  # Read-only comparison with an application-owned SHA-256 manifest.
  class CertifiedAssets
    Plan = Data.define(:added, :updated, :removed, :chunks)

    # Confirmations come from the application's trusted upload journal.
    # Return a lazy iterator so tiny chunk sizes cannot allocate huge arrays.
    def self.missing_chunks(plan, key, sha256:, size:, confirmed:)
      raise ArgumentError unless plan.instance_of?(Plan) && confirmed.is_a?(Array) && confirmed.size <= 100_000
      file = plan.chunks.fetch(key)
      raise ArgumentError unless sha256 == file[:sha256] && size.is_a?(Integer) && size == file[:size]

      count = file[:count]
      seen = {}
      confirmed.each do |index|
        raise ArgumentError unless index.is_a?(Integer) && index.between?(0, count - 1) && !seen.key?(index)
        seen[index] = true
      end
      count.times.lazy.reject { |index| seen.key?(index) }
    end

    # The caller owns the journal and must authenticate it before use.
    def self.resume_plan(plan, key, network:, canister_id:, batch:, journal:)
      raise ArgumentError unless network.is_a?(String) && network.match?(/\A[a-zA-Z0-9_.-]{1,64}\z/)
      raise ArgumentError unless batch.is_a?(Integer) && batch >= 0 && journal.is_a?(Hash)

      id = Principal.from_str(canister_id).to_str
      raise ArgumentError if id == 'aaaaa-aa'
      file = plan.chunks.fetch(key)
      scope = { 'network' => network, 'canister' => id, 'batch' => batch, 'key' => key,
                'sha256' => file.fetch(:sha256), 'chunk_size' => file.fetch(:size) }
      raise VerificationError unless scope.all? { |field, value| value.eql?(journal[field]) }

      missing_chunks(plan, key, sha256: file[:sha256], size: file[:size], confirmed: journal.fetch('confirmed'))
    end

    def initialize(gateway)
      raise ArgumentError unless gateway.instance_of?(HttpGateway)
      @gateway = gateway
    end

    def download(path, **limits)
      self.class.send(:validate, path)
      response = @gateway.get(path, **limits)
      raise ProtocolError, "Unexpected asset HTTP status #{response.status}" unless response.status == 200

      response.body
    end

    def plan_sync(directory, manifest:, chunk_size: 1 << 20)
      self.class.diff(directory, manifest: manifest, chunk_size: chunk_size)
    end

    def self.diff(directory, manifest:, chunk_size: 1 << 20)
      raise ArgumentError unless chunk_size.is_a?(Integer) && chunk_size.between?(1, 1 << 20)
      raise ArgumentError unless manifest.is_a?(Hash) && manifest.size <= 10_000
      remote = manifest.to_h do |key, digest|
        validate(key)
        raise ArgumentError unless digest.is_a?(String) && digest.b.match?(/\A[0-9a-f]{64}\z/)
        [key.dup, digest.dup]
      end
      raise ArgumentError unless File.directory?(directory) && !File.symlink?(directory)

      root = File.realpath(directory)
      local = {}
      chunks = {}
      Find.find(root, ignore_error: false) do |file|
        stat = File.lstat(file)
        next if stat.directory?
        raise ArgumentError unless stat.file? && local.size < 10_000
        key = '/' + file.delete_prefix(File.join(root, ''))
        validate(key)
        digest = Digest::SHA256.file(file).hexdigest
        local[key] = digest
        next if remote[key] == digest

        # A resume token must bind both the digest and the chunk size.
        chunks[key] = { sha256: digest, size: chunk_size, count: (stat.size + chunk_size - 1) / chunk_size }
      end
      added = local.keys - remote.keys
      Ractor.make_shareable(Plan.new(added.sort, (chunks.keys - added).sort, (remote.keys - local.keys).sort, chunks))
    end

    def self.validate(path)
      raise ArgumentError unless path.is_a?(String) && path.bytesize <= 1024 &&
                                 path.match?(%r{\A(?:/[A-Za-z0-9_.-]+)+\z}) && !path.split('/').intersect?(%w[. ..])
    end
    private_class_method :validate
  end
end

module IcAgent
  class CertifiedAssets
    # Advisory, read-only inventory. Remote metadata is never promoted to a
    # trusted digest or used as authorization to mutate a deployment.
    class Inventory
      # Only accept exact bytes from the caller's independently verified DID.
      # A method failure must never trigger a different adapter.
      def self.profile_for(did)
        raise ArgumentError unless did.is_a?(String) && did.bytesize <= 1 << 20

        %i[legacy static_site].find do |profile|
          File.binread(File.join(__dir__, "assets/#{profile}.did")) == did.b
        end || raise(ProtocolError, 'Unknown asset DID')
      end

      # Match both pins. Inventory results remain advisory after discovery.
      def self.discover(agent, canister_id:, module_sha256:)
        raise ArgumentError unless agent.instance_of?(Agent) && agent.verify_query_signatures?
        raise ArgumentError unless module_sha256.is_a?(String) && module_sha256.match?(/\A[0-9a-f]{64}\z/)

        id = Principal.from_str(canister_id).to_str.freeze
        raise ArgumentError if id == 'aaaaa-aa'

        pin = module_sha256.dup.freeze
        reader = agent.send(:operation_copy)
        reader.identity = Identity.anonymous
        # Verify both pins against the same certified state, even across upgrades.
        prefix = ['canister', Principal.from_str(id).bytes]
        paths = [prefix + ['module_hash'], prefix + ['metadata', 'candid:service']]
        certificate = reader.read_state_raw(id, paths)
        digest, did = paths.map do |path|
          status, bytes = Certificate.lookup_result(path, certificate)
          raise VerificationError unless status == :found && bytes.is_a?(String) && bytes.encoding == Encoding::BINARY

          bytes
        end
        raise VerificationError unless digest.bytesize == 32 && digest.unpack1('H*') == pin

        new(reader, canister_id: id, profile: profile_for(did))
      end

      def initialize(agent, canister_id:, profile:)
        raise ArgumentError unless agent.instance_of?(Agent) && agent.verify_query_signatures?
        raise ArgumentError unless %i[legacy static_site].include?(profile)

        @reader = agent.send(:operation_copy)
        @reader.identity = Identity.anonymous
        @id = Principal.from_str(canister_id).to_str.freeze
        raise ArgumentError if @id == 'aaaaa-aa'

        @profile = profile
        @schema = Ast::Compiler.compile(File.read(File.join(__dir__, "assets/#{profile}.did")))
      end

      def version
        @profile == :legacy ? query('api_version') : query('version')
      end

      def entries(max_pages: 32, max_items: 10_000)
        collect_pages(false, max_pages, max_items)
      end

      # Only compare against an independently supplied trusted manifest.
      # Remote rows can veto a plan, never introduce a removal or upload.
      def plan_sync(directory, manifest:, chunk_size: 1 << 20, max_pages: 32)
        raise ArgumentError unless manifest.is_a?(Hash) && manifest.size <= 10_000
        trusted = manifest.to_h { |key, digest| [key.dup, digest.dup] }
        plan = CertifiedAssets.diff(directory, manifest: trusted, chunk_size: chunk_size)
        actual = entries(max_pages: max_pages).to_h do |row|
          identity = row.fetch('encodings').find do |encoding|
            @profile == :legacy ? encoding.fetch('content_encoding') == 'identity' : encoding.fetch('encoding') == { 'Identity' => nil }
          end
          raise VerificationError, 'Missing identity encoding' unless identity
          digest = identity.fetch('sha256')
          digest = digest.first if @profile == :legacy
          raise VerificationError, 'Missing identity digest' unless digest && digest.size == 32

          [row.fetch('key'), digest.pack('C*').unpack1('H*')]
        end
        raise VerificationError, 'Inventory differs from trusted manifest' unless actual == trusted

        plan
      end

      def redirects(max_pages: 32, max_items: 10_000)
        raise ProtocolError unless @profile == :static_site

        collect_pages(true, max_pages, max_items)
      end

      def inspect
        '#<IcAgent::CertifiedAssets::Inventory>'
      end

      private

      def collect_pages(rules, pages, limit)
        raise ArgumentError unless pages.is_a?(Integer) && pages.between?(1, 128)
        raise ArgumentError unless limit.is_a?(Integer) && limit.between?(1, 10_000)

        result = []
        seen = {}
        cursor = []
        budget = { bytes: 16 << 20, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30 }
        pages.times do
          page = if rules
                   query('get_redirect_rules', result.length, budget: budget)
                 elsif @profile == :legacy
                   query('list', { 'start' => [result.length], 'length' => [500] }, budget: budget)
                 else
                   query('get_asset_details', cursor, budget: budget)
                 end
          return Ractor.make_shareable(result) if page.empty?
          raise ProtocolError, 'Inventory size' if page.size > limit - result.size

          unless rules
            page.each do |row|
              key = row.fetch('key')
              # Remote keys are opaque Candid text, never local file paths.
              raise ProtocolError, 'Invalid remote key' unless key.bytesize.between?(1, 4096)
              raise ProtocolError, 'Invalid site key' if @profile == :static_site && !key.start_with?('/')
              raise ProtocolError, 'Invalid inventory cursor' if seen[key] || (@profile == :static_site && cursor.first && key <= cursor.first)

              seen[key] = true
              cursor = [key]
              encodings = {}
              row.fetch('encodings').each do |entry|
                encoding = entry['encoding'] || entry.fetch('content_encoding')
                digest = entry.fetch('sha256')
                digest = digest.first if @profile == :legacy
                raise ProtocolError, 'Invalid encoding' if encodings[encoding] || (digest && digest.size != 32)

                encodings[encoding] = true
              end
            end
          end
          result.concat(page)
        end
        raise ProtocolError, 'Inventory page limit'
      end

      def query(name, *values, budget: nil)
        inputs, outputs, mode = @schema.fetch(name)
        raise ProtocolError unless mode == 'query' && inputs.size == values.size

        args = inputs.zip(values).map { |t, v| { type: t, value: v } }
        timeout = budget ? budget[:deadline] - Process.clock_gettime(Process::CLOCK_MONOTONIC) : 30
        raise TimeoutError unless timeout.positive?

        reply = @reader.query_bytes(@id, name, Candid.encode_bytes(args), timeout: timeout)
        if budget
          budget[:bytes] -= reply.bytesize
          raise ProtocolError, 'Inventory budget exhausted' if budget[:bytes].negative?
          raise TimeoutError if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= budget[:deadline]
        end
        raise ProtocolError, 'Inventory reply too large' if reply.bytesize > 2 << 20

        Candid.decode_bytes(reply, outputs, exact_arity: true).first.fetch('value')
      end
    end
  end
end
