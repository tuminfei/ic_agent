# frozen_string_literal: true

module IcAgent
  class PublicCanisters
    snapshot = File.expand_path('../../../../docs/protocol/public-canisters-1.9.json', __dir__)
    directory = JSON.parse(File.binread(snapshot), freeze: true)
    CATEGORIES = directory.fetch('categories')
    TEST_DEPLOYMENTS = directory.fetch('test_deployments')
    private_constant :CATEGORIES, :TEST_DEPLOYMENTS

    # Never traverse the caller's agent, client configuration or headers in logs.
    module SafeInspection
      def inspect
        "#<#{self.class}>"
      end
    end
    private_constant :SafeInspection
    include SafeInspection

    class Reader < Canister
      def invoke(name, *values)
        raise ProtocolError, 'Unsupported public query' unless @service[name.to_s]&.last == 'query'

        result = super
        raise DecodeError, 'Expected one public query result' unless result.is_a?(Array) && result.size == 1

        result
      end
    end
    private_constant :Reader

    class Directory
      def initialize(category)
        @rows = CATEGORIES.fetch(category.to_s)
      end

      def names
        @rows.keys.freeze
      end

      def fetch(name)
        @rows.fetch(name.to_s)
      end
    end

    class Assets
      include SafeInspection

      def initialize(agent)
        @agent = agent
        @entries = CATEGORIES.fetch('assets').values.flatten.to_h { |row| [row.fetch('symbol'), row] }.freeze
      end

      def symbols
        @entries.keys.freeze
      end

      def fetch(symbol, chain_id: nil)
        row = @entries.fetch(symbol.to_s)
        raise ArgumentError, 'Unexpected or missing ERC20 chain ID' unless row['chain_id'].eql?(chain_id)

        Asset.new(@agent, row)
      end

      def owns?(asset)
        asset.instance_of?(Asset) && @entries[asset.symbol].equal?(asset.details) && asset.agent.equal?(@agent)
      end
    end

    class Asset
      attr_reader :details, :agent

      def initialize(agent, details)
        @agent = agent
        @details = details
        freeze
      end

      def symbol
        @details.fetch('symbol')
      end

      def inspect
        "#<IcAgent::PublicCanisters::Asset #{symbol}>"
      end
    end

    class Bridges
      include SafeInspection

      def initialize(agent, assets)
        @agent = agent
        @assets = assets
      end

      def for_asset(asset)
        raise ArgumentError, 'Expected a registered bridge asset' unless @assets.owns?(asset) && asset.details['bridge']

        Bridge.new(@agent, @assets, asset, CATEGORIES.fetch('bridges').fetch(asset.details.fetch('bridge')))
      end
    end

    class Bridge
      include SafeInspection

      attr_reader :asset, :minter_id

      def initialize(agent, assets, asset, config)
        @assets = assets
        @agent = agent
        @asset = asset
        @minter_id = config.fetch('minter')
        @orchestrator = config['orchestrator']
      end
    end
  end
end
