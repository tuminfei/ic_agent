# frozen_string_literal: true

# Run only in a dedicated RSpec process to exercise all existing trust fixtures.
require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'
backend = IcAgent::NativeBLS.new(ENV.fetch('IC_NATIVE_LIB'))
IcAgent::Certification.prepend(Module.new do
  define_method(:initialize) do |root, **options|
    super(root, **options.merge(native_bls: options.fetch(:native_bls, backend)))
  end
end)
