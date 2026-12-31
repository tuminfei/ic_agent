# frozen_string_literal: true

module IcAgent
  class Portfolio
    Entry = Data.define(:index, :asset, :amount, :error)

    Capability = Data.define(:index, :asset, :details, :error)

    def initialize(directory)
      raise ArgumentError unless directory.instance_of?(PublicCanisters)
      @assets = directory.assets
    end

    def balances(account:, assets:, concurrency: 4)
      raise ArgumentError unless account.instance_of?(Standards::Account)

      batch(assets, concurrency) { |index, asset| read(index, asset, account) }
    end

    def capabilities(assets:, concurrency: 4)
      batch(assets, concurrency) do |index, asset|
        Capability.new(index, asset, asset.capabilities, nil)
      rescue IcAgent::Error => e
        Capability.new(index, asset, nil, e.class.name)
      end
    end

    private

    def batch(assets, concurrency)
      raise ArgumentError unless assets.is_a?(Array)
      raise ArgumentError unless concurrency.is_a?(Integer) && concurrency.between?(1, 16)
      items = assets.dup
      raise ArgumentError unless items.size <= 256 && items.all? { |asset| @assets.owns?(asset) }

      pending = Queue.new
      items.each_index { |index| pending << index }
      pending.close
      results = Array.new(items.size)
      workers = []
      begin
        [concurrency, items.size].min.times do
          workers << Thread.new do
            while (index = pending.pop)
              asset = items[index]
              results[index] = yield index, asset
            end
          end
        end
        workers.each(&:value)
      ensure
        workers.each(&:join)
      end
      results.freeze
    end

    def read(index, asset, account)
      amount = asset.ledger.balance_of(account)
      raise ProtocolError unless amount.is_a?(Integer) && amount >= 0
      Entry.new(index, asset, amount, nil)
    rescue IcAgent::Error => e
      Entry.new(index, asset, nil, e.class.name)
    end
  end
end
