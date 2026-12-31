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
    ProxyRequest = Data.define(:canister, :method_name, :arguments, :max_cycles) do
      def inspect
        "#<IcAgent::PublicCanisters::ProxyRequest #{method_name}>"
      end
      alias to_s inspect
    end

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

module IcAgent
  class PublicCanisters
    SERVICES = {
      bitcoin: %w[bitcoin_get_block_headers bitcoin_get_current_fee_percentiles],
      evm: %w[eth_getLogs eth_getTransactionReceipt eth_getBlockByNumber eth_feeHistory eth_getTransactionCount],
      solana: %w[getBalance getSignatureStatuses getAccountInfo getSlot getTokenAccountBalance getTransaction getSignaturesForAddress], xrc: %w[get_exchange_rate], llm: %w[v1_chat]
    }.freeze
    private_constant :SERVICES

    def deployed_snses
      service_reader(:sns_wasm, governance).invoke(:list_deployed_snses, {}).first.fetch('instances')
    end

    def proposals(before: nil, limit: 20, statuses: [])
      unless limit.is_a?(Integer) && limit.between?(1, 100) &&
             (before.nil? || (before.is_a?(Integer) && before.between?(0, 2**64 - 1))) &&
             statuses.is_a?(Array) && statuses.all? { |s| s.is_a?(Integer) && s.between?(1, 5) }
        raise ArgumentError, 'Invalid proposal filters'
      end
      args = { 'limit' => limit, 'before_proposal' => before ? [{ 'id' => before }] : [],
               'exclude_topic' => [], 'include_status' => statuses, 'include_reward_status' => [],
               'include_all_manage_neuron_proposals' => [], 'omit_large_fields' => [true],
               'return_self_describing_action' => [] }
      id = governance.fetch(:nns_governance).fetch('canister')
      rows = Standards::Governance.new(@agent, id).query(:list_proposals, args).fetch('proposal_info')
      ids = rows.map do |row|
        option = row.fetch('id')
        raise ProtocolError, 'Missing NNS proposal ID' unless option.size == 1

        option.first.fetch('id')
      end
      unless rows.size <= limit && ids.each_cons(2).all? { |a, b| a > b } && (!before || ids.all? { |i| i < before })
        raise ProtocolError, 'Invalid NNS page'
      end
      rows
    end

    def each_proposal(max_pages:, limit: 20, statuses: [])
      raise ArgumentError unless max_pages.is_a?(Integer) && max_pages.between?(1, 100)
      return enum_for(__method__, max_pages: max_pages, limit: limit, statuses: statuses) unless block_given?

      cursor = nil
      max_pages.times do
        page = proposals(before: cursor, limit: limit, statuses: statuses)
        break if page.empty?

        cursor = page.last.fetch('id').first.fetch('id')
        page.each { |row| yield row }
      end
      cursor
    end

    # Preserve upstream errors. Successful quotes are advisory, never settlement.
    def exchange_rate_result(request, bytes, max_age:, now: Time.now.to_i)
      raise ArgumentError unless request.is_a?(ProxyRequest) && request.method_name == 'get_exchange_rate'
      raise ArgumentError unless max_age.is_a?(Integer) && max_age >= 0 && now.is_a?(Integer)

      type = INPUTS.fetch('get_exchange_rate').first
      input = Candid.decode_bytes(request.arguments, type, exact_arity: true).first.fetch('value')
      result = decode_proxy(request, bytes)
      return result if result.key?('Err')

      rate = result.fetch('Ok')
      raise ProtocolError unless %w[base_asset quote_asset].all? { |key| rate.fetch(key) == input.fetch(key) }
      stamp = rate.fetch('timestamp')
      raise ProtocolError unless stamp.between?(now - max_age, now)
      raise ProtocolError if input['timestamp'].any? && stamp != input['timestamp'].first.div(60) * 60

      result
    end

    def bitcoin_fees_request(max_cycles:)
      plan(:bitcoin, 'bitcoin_get_current_fee_percentiles', [{ 'network' => { 'mainnet' => nil } }], max_cycles)
    end

    def bitcoin_headers_request(from:, to:, max_cycles:)
      unless from.is_a?(Integer) && to.is_a?(Integer) && from >= 0 && to.between?(from, from + 99) && to < 2**32
        raise ArgumentError, 'Invalid Bitcoin heights'
      end
      plan(:bitcoin, 'bitcoin_get_block_headers',
           [{ 'network' => { 'mainnet' => nil }, 'start_height' => from, 'end_height' => [to] }], max_cycles)
    end

    def evm_transaction_count_request(address:, number:, max_cycles:)
      raise ArgumentError unless bridges.for_asset(assets.fetch('ckETH')).valid_recipient?(address)
      raise ArgumentError unless number.is_a?(Integer) && number.between?(0, 2**64 - 1)

      args = { 'address' => address, 'block' => { 'Number' => number } }
      plan(:evm, 'eth_getTransactionCount', [{ 'EthMainnet' => [] }, [], args], max_cycles)
    end

    def evm_fee_history_request(number:, count:, percentiles: [], max_cycles:)
      raise ArgumentError unless number.is_a?(Integer) && number.between?(0, 2**64 - 1)
      raise ArgumentError unless count.is_a?(Integer) && count.between?(1, [number + 1, 1024].min)
      raise ArgumentError unless percentiles.is_a?(Array) && percentiles.size <= 101 &&
                                 percentiles.all? { |n| n.is_a?(Integer) && n.between?(0, 100) } &&
                                 percentiles.each_cons(2).all? { |a, b| a < b }

      args = { 'blockCount' => count, 'newestBlock' => { 'Number' => number },
               'rewardPercentiles' => percentiles.empty? ? [] : [percentiles] }
      plan(:evm, 'eth_feeHistory', [{ 'EthMainnet' => [] }, [], args], max_cycles)
    end

    def solana_slot_request(max_cycles:)
      plan(:solana, 'getSlot', [{ 'Default' => { 'Mainnet' => nil } }, [], []], max_cycles)
    end

    def solana_account_request(address:, max_cycles:)
      raise ArgumentError unless bridges.for_asset(assets.fetch('ckSOL')).valid_recipient?(address)

      args = { 'pubkey' => address, 'commitment' => [], 'encoding' => [], 'dataSlice' => [], 'minContextSlot' => [] }
      plan(:solana, 'getAccountInfo', [{ 'Default' => { 'Mainnet' => nil } }, [], args], max_cycles)
    end

    def rpc_result(request, bytes)
      raise ArgumentError unless (SERVICES[:solana] + SERVICES[:evm]).include?(request.method_name)

      result = decode_proxy(request, bytes)
      if result.key?('Inconsistent')
        return { status: :inconsistent, providers: result.fetch('Inconsistent') }
      end
      outcome = result.fetch('Consistent')
      return { status: :error, error: outcome.fetch('Err') } if outcome.key?('Err')

      { status: :ok, value: outcome.fetch('Ok') }
    end

    def evm_receipt_request(hash:, max_cycles:)
      raise ArgumentError unless hash.is_a?(String) && hash.match?(/\A0x[0-9a-fA-F]{64}\z/)

      plan(:evm, 'eth_getTransactionReceipt', [{ 'EthMainnet' => [] }, [], hash], max_cycles)
    end

    def evm_block_request(number:, max_cycles:)
      raise ArgumentError unless number.is_a?(Integer) && number.between?(0, 2**64 - 1)

      plan(:evm, 'eth_getBlockByNumber', [{ 'EthMainnet' => [] }, [], { 'Number' => number }], max_cycles)
    end

    def solana_balance_request(address:, max_cycles:)
      raise ArgumentError unless bridges.for_asset(assets.fetch('ckSOL')).valid_recipient?(address)

      options = { 'pubkey' => address, 'commitment' => [], 'minContextSlot' => [] }
      plan(:solana, 'getBalance', [{ 'Default' => { 'Mainnet' => nil } }, [], options], max_cycles)
    end

    def solana_token_balance_request(address:, max_cycles:)
      raise ArgumentError unless bridges.for_asset(assets.fetch('ckSOL')).valid_recipient?(address)

      args = { 'pubkey' => address, 'commitment' => [] }
      plan(:solana, 'getTokenAccountBalance', [{ 'Default' => { 'Mainnet' => nil } }, [], args], max_cycles)
    end

    def solana_signatures_request(address:, before:, max_cycles:, limit: 50)
      raise ArgumentError unless bridges.for_asset(assets.fetch('ckSOL')).valid_recipient?(address)
      raise ArgumentError unless limit.is_a?(Integer) && limit.between?(1, 1000)
      check_signature(before)
      args = { 'pubkey' => address, 'before' => [before], 'until' => [], 'commitment' => [],
               'minContextSlot' => [], 'limit' => [limit] }
      plan(:solana, 'getSignaturesForAddress', [{ 'Default' => { 'Mainnet' => nil } }, [], args], max_cycles)
    end

    def solana_transaction_request(signature:, max_cycles:)
      check_signature(signature)
      args = { 'signature' => signature, 'commitment' => [], 'maxSupportedTransactionVersion' => [0],
               'encoding' => [{ 'base64' => nil }] }
      plan(:solana, 'getTransaction', [{ 'Default' => { 'Mainnet' => nil } }, [], args], max_cycles)
    end

    def solana_status_request(signature:, max_cycles:)
      check_signature(signature)
      options = { 'signatures' => [signature], 'searchTransactionHistory' => [] }
      plan(:solana, 'getSignatureStatuses', [{ 'Default' => { 'Mainnet' => nil } }, [], options], max_cycles)
    end

    # Decode untrusted proxy output. Preserve Err and Inconsistent variants.
    def decode_proxy(request, bytes)
      service = SERVICES.find { |_, methods| methods.include?(request.method_name) }&.first
      unless service && service_entry(service)['canister'] == request.canister && bytes.is_a?(String) &&
             bytes.encoding == Encoding::BINARY && bytes.bytesize <= 4_194_304
        raise ArgumentError, 'Invalid public service response'
      end
      returns = service_signature(service, request.method_name)[1]
      rows = Candid.decode_bytes(bytes, returns, exact_arity: true)
      raise DecodeError, 'Invalid proxy response' unless rows.size == 1

      rows.first.fetch('value')
    end

    private

    def check_signature(signature)
      bridge = bridges.for_asset(assets.fetch('ckSOL'))
      unless signature.is_a?(String) && signature.ascii_only? && signature.size.between?(64, 88) &&
             bridge.send(:base58, signature)&.bytesize == 64
        raise ArgumentError, 'Invalid Solana signature'
      end
    end

    def service_reader(service, directory)
      Reader.new(@agent, directory.fetch(service).fetch('canister'), File.read(File.join(__dir__, "registry/#{service}.did")))
    end

    def service_entry(service)
      { xrc: oracle, llm: ai }.fetch(service, rpc).fetch(service)
    end

    def service_signature(service, method)
      raise ProtocolError unless SERVICES.fetch(service).include?(method)

      source = File.read(File.join(__dir__, "registry/#{service}.did"))
      Ast::Compiler.compile(source).fetch(method)
    end

    def plan(service, method, values, budget)
      details = service_entry(service)
      raise ArgumentError unless budget.is_a?(Integer) && budget.positive?
      raise ProtocolError unless details.fetch('methods').fetch(method) == 'application_proxy'

      args = service_signature(service, method).first.zip(values).map { |t, v| { type: t, value: v } }
      ProxyRequest.new(details.fetch('canister'), method, Candid.encode_bytes(args).freeze, budget)
    end
  end
end

module IcAgent
  class PublicCanisters
    class Asset
      def capabilities
        { ledger: details.fetch('ledger'), index: details['index'], bridge: details['bridge'],
          chain_id: details['chain_id'], standards: supported_standards.map { |s| s.fetch('name') }.freeze }.freeze
      end
    end

    # The CMC query and the certified leaf must describe exactly the same rate.
    def certified_icp_rate(max_age: 3600)
      raise ArgumentError unless max_age.is_a?(Integer) && max_age.positive? && @agent.instance_of?(Agent)

      id = system.fetch(:cmc).fetch('canister')
      verifier = @agent.send(:certification)
      result = service_reader(:cmc, system).invoke(:get_icp_xdr_conversion_rate).first
      tree = CBOR.decode(result.fetch('hash_tree').pack('C*'), max_items: 4096)
      tree = tree.value if tree.is_a?(CBOR::Tagged) && tree.tag == 55_799
      Witness.validate(tree, 0)
      cert = Certification.decode(result.fetch('certificate').pack('C*'), max_items: 16_384)
      verifier.certified_data!(cert, id, Certificate.reconstruct(tree))
      wrapper = CBOR::Tagged.new(55_799, { 'tree' => tree })
      status, bytes = Certificate.lookup_result(['ICP_XDR_CONVERSION_RATE'], wrapper)
      raise VerificationError unless status == :found

      types = Candid::BaseTypes
      rate_type = types.record('timestamp_seconds' => types.nat64, 'xdr_permyriad_per_icp' => types.nat64)
      data = Candid.decode_bytes(bytes, [rate_type], exact_arity: true).first.fetch('value')
      unless data == result.fetch('data') && (Time.now.to_i - data.fetch('timestamp_seconds')).between?(0, max_age)
        raise VerificationError, 'Expired or inconsistent ICP rate'
      end
      data.freeze
    rescue IndexError, CBOR::MalformedFormatError, EOFError
      raise VerificationError, 'Invalid CMC proof'
    end
  end
end

module IcAgent
  class PublicCanisters
    # Test deployments are deliberately outside the production asset registry.
    def self.test_deployment(chain)
      raise ArgumentError unless %i[bitcoin_testnet4 ethereum_sepolia].include?(chain)

      TEST_DEPLOYMENTS.fetch(chain.to_s)
    end

    def rpc_providers(service)
      raise ArgumentError unless %i[evm solana].include?(service)

      service_reader(service, rpc).invoke(:getProviders).first
    end

    # The cost query accepts the same Candid arguments as the paid method.
    # Only pinned read plans are eligible. Never call the paid method here.
    def rpc_cost(request)
      raise ArgumentError unless request.instance_of?(ProxyRequest) && request.max_cycles.is_a?(Integer) &&
                                 request.max_cycles.positive? && request.arguments.is_a?(String) &&
                                 request.arguments.encoding == Encoding::BINARY && request.arguments.bytesize <= 4 << 20
      service = %i[evm solana].find { |kind| SERVICES.fetch(kind).include?(request.method_name) }
      raise ArgumentError unless service && request.canister == rpc.fetch(service).fetch('canister')

      method = "#{request.method_name}CyclesCost"
      source = File.read(File.join(__dir__, "registry/#{service}.did"))
      types, returns, mode = Ast::Compiler.compile(source).fetch(method)
      raise ProtocolError unless mode == 'query'

      args = request.arguments.dup.freeze
      chain = Candid.decode_bytes(args, types, exact_arity: true).first.fetch('value')
      expected = service == :evm ? { 'EthMainnet' => [] } : { 'Default' => { 'Mainnet' => nil } }
      raise ProtocolError, 'Unexpected RPC chain' unless chain == expected

      raw = @agent.query_bytes(rpc.fetch(service).fetch('canister'), method, args)
      result = Candid.decode_bytes(raw, returns, exact_arity: true).first.fetch('value')
      return { error: result.fetch('Err') } if result.key?('Err')

      cost = result.fetch('Ok')
      { cycles: cost, within_budget: cost <= request.max_cycles }
    end
  end
end
