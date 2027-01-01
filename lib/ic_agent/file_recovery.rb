# frozen_string_literal: true

require 'tempfile'

module IcAgent
  # One operation in an application-owned, private, local directory.
  # A surviving record always means reconcile, never resubmit.
  class FileRecovery
    def initialize(directory:, operation:, network:, key:)
      raise ArgumentError unless operation.is_a?(String) && /\A[a-zA-Z0-9_-]{1,96}\z/.match?(operation)
      raise ArgumentError unless network.is_a?(String) && /\A[a-zA-Z0-9_.-]{1,128}\z/.match?(network)
      raise ArgumentError unless key.is_a?(String) && key.bytesize == 32

      @directory = File.realpath(directory).freeze
      stat = File.stat(@directory)
      raise ArgumentError unless stat.directory? && stat.owned? && (stat.mode & 0o077).zero?

      @path = File.join(@directory, "#{operation}.receipt").freeze
      @key = OpenSSL::HMAC.digest('SHA256', key, "ic_agent/file/v1\0#{network}\0#{operation}").freeze
      freeze
    end

    def inspect
      '#<IcAgent::FileRecovery>'
    end

    # No replace, even if two processes submit concurrently.
    def persist(context, id)
      record = RecoveryRecord.dump(context, id, @key)
      Tempfile.create('pending', @directory, binmode: true) do |file|
        raise IOError unless file.write(record) == record.bytesize

        file.fsync
        yield file if block_given?
        File.link(file.path, @path)
        sync_directory
      end
      nil
    rescue Errno::EEXIST
      raise AgentError, 'Operation already recorded, reconcile before continuing', cause: nil
    end

    # Keep the lock through the caller's status check and business commit.
    # Cleanup is explicit and only occurs after a successful block.
    def reconcile(actor, method, clear: false)
      raise ArgumentError unless block_given? && (clear.equal?(true) || clear.equal?(false))

      File.open(@path, File::RDONLY | File::NOFOLLOW) do |file|
        raise AgentError, 'Operation already being reconciled' unless file.flock(File::LOCK_EX | File::LOCK_NB)
        raise VerificationError unless File.identical?(file, @path) && file.stat.file?

        receipt = actor.restore_update(method, record: file.read(133), key: @key)
        result = yield receipt
        if clear
          File.unlink(@path)
          sync_directory
        end
        result
      end
    end

    private

    # The caller retains the open original inode only through submission.
    # Never unlink a pre-existing record or one owned by a reconciler.
    def discard_unsent(file)
      return unless file.flock(File::LOCK_EX | File::LOCK_NB) && File.identical?(file, @path)

      File.unlink(@path)
      sync_directory
    end

    def sync_directory
      File.open(@directory, File::RDONLY, &:fsync)
    end
  end
end
