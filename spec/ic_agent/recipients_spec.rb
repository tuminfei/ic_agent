# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Bridge address checks' do
  # BIP-350 vectors and synthetic Base58Check payloads (20 bytes of 01).
  let(:catalog) { IcAgent::PublicCanisters.new(Object.new, network: :ic) }

  def bridge(symbol)
    token = %w[ckUSDT ckUSDC].include?(symbol)
    catalog.bridges.for_asset(catalog.assets.fetch(symbol, chain_id: token ? 1 : nil))
  end

  it 'rejects wrong networks, bad checksums and invalid witness lengths before reads' do
    btc = bridge('ckBTC')
    doge = bridge('ckDOGE')
    valid = %w[1BoatSLRHtKNngkdXEeobR76b53LETtpyT BC1QW508D6QEJXTDG4Y5R3ZARVARY0C5XW7KV8F3T4
               bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0]
    valid.each do |address|
      expect(btc.valid_recipient?(address)).to be(true)
      expect(doge.valid_recipient?(address)).to be(false)
      expect(btc.valid_recipient?(address[0...-1] + 'x')).to be(false)
    end
    %w[D5EQRCnPMXmRvUoZwC7gu7fYspean3PQ9a 9rXaYLQ5g64RP1gsjqT927VFqnb37FVVVF].each do |address|
      expect(doge.valid_recipient?(address)).to be(true)
      expect(btc.valid_recipient?(address)).to be(false)
    end
    %w[mfcGAzvis9JQAb6avB6WBGiGrgWzLxuGaC bc1q bc1].each do |bad|
      expect { btc.preview_withdrawal(amount: 1, recipient: bad) }.to raise_error(ArgumentError)
    end
  end

  it 'checks Solana length and EVM syntax' do
    expect(bridge('ckSOL').valid_recipient?('1' * 32)).to be(true)
    expect(bridge('ckSOL').valid_recipient?('1' * 31)).to be(false)
    %w[ckETH ckUSDC ckUSDT].each do |symbol|
      expect(bridge(symbol).valid_recipient?('0x' + 'a' * 40)).to be(true)
      expect(bridge(symbol).valid_recipient?('0xA' + 'a' * 39)).to be(false)
    end
  end
end
