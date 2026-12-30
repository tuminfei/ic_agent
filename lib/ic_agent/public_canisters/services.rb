# frozen_string_literal: true

module IcAgent
  class PublicCanisters
    # Minimal input projections. These plans cannot sign, spend cycles or submit.
    INPUTS = Ast::Compiler.compile(<<~DID)
      type Asset = record { symbol: text; class: variant { Cryptocurrency; FiatCurrency } };
      type Block = variant { Number: nat };
      service : {
        get_exchange_rate: (record { base_asset: Asset; quote_asset: Asset; timestamp: opt nat64 }) -> ();
        eth_getLogs: (variant { EthMainnet: opt vec variant { PublicNode } }, opt record {},
          record { fromBlock: opt Block; toBlock: opt Block; addresses: vec text; topics: opt vec vec text }) -> ();
      }
    DID
    private_constant :INPUTS
    ProxyRequest = Data.define(:canister, :method_name, :arguments, :max_cycles)

    def proposal_info(id)
      raise ArgumentError, 'Expected nat64 proposal ID' unless id.is_a?(Integer) && id.between?(0, 2**64 - 1)

      details = governance.fetch(:nns_governance)
      result = Standards::Governance.new(@agent, details.fetch('canister')).query(:get_proposal_info, id)
      raise ProtocolError, 'Invalid proposal option' unless result.is_a?(Array) && result.size <= 1

      result.first
    end

    def exchange_rate_request(base:, quote:, max_cycles:, timestamp: nil)
      unless [base, quote].all? { |s| s.is_a?(String) && s.ascii_only? && s.match?(/\A[A-Z0-9]{1,12}\z/) }
        raise ArgumentError, 'Expected uppercase asset codes'
      end
      unless timestamp.nil? || (timestamp.is_a?(Integer) && timestamp.between?(0, 2**64 - 1))
        raise ArgumentError, 'Expected nat64 seconds'
      end

      request = { 'base_asset' => { 'symbol' => base, 'class' => { 'Cryptocurrency' => nil } },
                  'quote_asset' => { 'symbol' => quote, 'class' => { 'FiatCurrency' => nil } },
                  'timestamp' => timestamp.nil? ? [] : [timestamp] }
      proxy_request(oracle.fetch(:xrc), 'get_exchange_rate', [request], max_cycles)
    end

    def evm_logs_request(address:, from:, to:, max_cycles:)
      unless from.is_a?(Integer) && to.is_a?(Integer) && from >= 0 && to.between?(from, from + 499) && to < 2**64
        raise ArgumentError, 'Expected at most 500 consecutive blocks'
      end
      bridge = bridges.for_asset(assets.fetch('ckETH'))
      raise ArgumentError, 'Invalid Ethereum address' unless bridge.valid_recipient?(address)

      args = { 'fromBlock' => [{ 'Number' => from }], 'toBlock' => [{ 'Number' => to }],
               'addresses' => [address], 'topics' => [] }
      proxy_request(rpc.fetch(:evm), 'eth_getLogs', [{ 'EthMainnet' => [] }, [], args], max_cycles)
    end

    private

    def proxy_request(details, name, values, budget)
      raise ArgumentError, 'Expected positive integer cycle cap' unless budget.is_a?(Integer) && budget.positive?
      raise ProtocolError, 'Unrecognized proxy route' unless details.fetch('methods')[name] == 'application_proxy'

      args = INPUTS.fetch(name).first.zip(values).map { |type, value| { type: type, value: value } }
      ProxyRequest.new(details.fetch('canister'), name, Candid.encode_bytes(args).freeze, budget)
    end
  end
end
