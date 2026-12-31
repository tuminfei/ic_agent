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
