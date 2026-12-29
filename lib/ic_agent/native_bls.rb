# frozen_string_literal: true

module IcAgent
  # Explicitly loaded from a trusted, locally built library. No library search.
  class NativeBLS
    def initialize(path)
      unless path.is_a?(String) && path.start_with?('/') && File.file?(path)
        raise ArgumentError, 'Expected an absolute native library path'
      end

      require 'fiddle'
      @handle = Fiddle.dlopen(File.realpath(path))
      @verify = Fiddle::Function.new(@handle['ic_agent_verify_root_v1'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT)
      freeze
    end

    def verify(signature, key, root)
      return false unless signature.bytesize == 48 && key.bytesize == 96 && root.bytesize == 32

      # Keep the argument in native memory while Fiddle releases the GVL.
      Fiddle::Pointer.malloc(176, Fiddle::RUBY_FREE) do |buffer|
        buffer[0, 176] = signature.b + key.b + root.b
        @verify.call(buffer) == 1
      end
    end
  end
end
