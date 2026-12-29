# frozen_string_literal: true

# Synthetic settlement journal. No agent, key, network or signing capability.
class Redemption
  attr_reader :balances, :allowances, :events

  def initialize(amounts, balances, allowances, events = [])
    raise ArgumentError unless [%w[ckBTC], %w[ckETH], %w[ckETH ckUSDT]].include?(amounts.keys.sort)
    raise ArgumentError unless amounts.all? { |_, n| n.is_a?(Integer) && n.positive? }

    @amounts = amounts.dup.freeze
    @balances = balances.dup
    @allowances = allowances.dup
    @events = events.dup
  end

  def approve(asset, expected:, fee:, expires_at:, now:, id:)
    amount = @amounts.fetch(asset)
    raise ArgumentError unless fee.is_a?(Integer) && fee >= 0 && expires_at > now
    raise 'Approval conflict' unless @allowances.fetch(asset) == expected && @balances.fetch(asset) >= fee + amount
    raise 'Already submitted' if submitted? || @events.any? { |event| event[1] == asset }

    record(:approved, asset, id, expires_at)
    @balances[asset] -= fee
    @allowances[asset] = amount
  end

  def submit(id:, now:)
    raise 'Already submitted' if submitted?
    @amounts.each do |asset, amount|
      approved = @events.find { |stage, token| stage == :approved && token == asset }
      raise 'Approval required' unless approved && approved.last > now && @allowances[asset] == amount
    end
    record(:pending, nil, id)
  end

  def reconcile(id, burns, status, external: nil)
    raise 'Unrelated or resolved' unless @events.last == [:pending, nil, id]
    raise 'Invalid result' unless %i[rejected refund sent].include?(status) && (burns.keys - @amounts.keys).empty?
    raise 'Invalid burn ID' unless burns.values.all? { |index| index.is_a?(Integer) && index >= 0 }
    raise 'Missing refunded burn' if status == :refund && burns.empty?
    if status == :sent && (burns.size != @amounts.size || !external.is_a?(String) || external.strip.empty?)
      raise 'Partial or missing transfer'
    end
    raise 'Unexpected burn' if status == :rejected && !burns.empty?

    burns.each_key do |token|
      amount = @amounts.fetch(token)
      @balances[token] -= amount unless status == :refund
      @allowances[token] -= amount
    end
    @events << [status, burns.dup.freeze, id, external]
  end

  private

  def submitted?
    @events.any? { |event| event.first == :pending }
  end

  def record(stage, token, id, *details)
    raise 'Duplicate ID' if @events.any? { |event| event[2] == id }

    @events << [stage, token, id, *details].freeze
  end
end
