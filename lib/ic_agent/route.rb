# frozen_string_literal: true

module IcAgent
  class Subnet
    attr_reader :id

    def initialize(id)
      @id = id.is_a?(String) ? Principal.from_str(id) : id
      raise ArgumentError, 'Invalid subnet ID' unless @id.is_a?(Principal)

      freeze
    end

    def bytes
      @id.bytes
    end
  end

  module Route
    module_function

    def endpoint(target, operation)
      kind, id = target.is_a?(Subnet) ? ['subnet', target.id] : ['canister', target]
      principal = id.is_a?(Principal) ? id : Principal.from_str(id)
      version = { query: 3, read_state: 3, call: 4 }.fetch(operation)
      "/api/v#{version}/#{kind}/#{principal.to_str}/#{operation}"
    end

    def validate!(target, canister, method, kind)
      return unless target.is_a?(Subnet)

      allowed = kind == :query ? %w[list_canisters] : %w[create_canister provisional_create_canister_with_cycles]
      raise ProtocolError, 'Unsupported subnet method' unless canister.empty? && allowed.include?(method)
    end
  end
end
