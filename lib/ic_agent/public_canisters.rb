# frozen_string_literal: true

require 'json'
require_relative 'public_canisters/registry/catalog'

module IcAgent
  # Pinned mainnet directory. No discovery, network or authorization on lookup.
  class PublicCanisters
    attr_reader :assets, :bridges, :rpc, :system, :governance, :oracle, :ai

    def initialize(agent, network:)
      raise ArgumentError, 'Expected explicit :ic network' unless network == :ic

      @agent = agent
      @assets = Assets.new(agent)
      @bridges = Bridges.new(agent, @assets)
      @rpc = Directory.new(:rpc)
      @system = Directory.new(:system)
      @governance = Directory.new(:governance)
      @oracle = Directory.new(:oracle)
      @ai = Directory.new(:ai)
    end

    private

    def session_agent
      @agent
    end
  end
end

require_relative 'public_canisters/assets/index'
require_relative 'public_canisters/bridges/preview'
require_relative 'public_canisters/bridges/address'
require_relative 'public_canisters/services'
require_relative 'public_canisters/bitcoin'
