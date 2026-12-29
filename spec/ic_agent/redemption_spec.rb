# frozen_string_literal: true

require 'spec_helper'
require_relative '../../test/experimental/redemption'

RSpec.describe Redemption do
  it 'keeps separate token and gas approvals across a lost response and partial refund' do
    amounts = { 'ckUSDT' => 5, 'ckETH' => 2 }
    job = described_class.new(amounts, amounts.transform_values { 20 }, amounts.transform_values { 0 })
    options = { expected: 0, fee: 1, now: 1, expires_at: 5 }
    job.approve('ckUSDT', **options, id: 'a')
    expect { job.submit(id: 'w', now: 2) }.to raise_error(/required/)
    job.approve('ckETH', **options, id: 'b')
    expect { job.submit(id: 'w', now: 5) }.to raise_error(/required/)
    job.submit(id: 'w', now: 2)
    resumed = described_class.new(amounts, job.balances, job.allowances, job.events)
    expect { resumed.submit(id: 'retry', now: 3) }.to raise_error(/submitted/)
    expect { resumed.reconcile('w', { 'ckETH' => 1 }, :sent) }.to raise_error(/Partial/)
    resumed.reconcile('w', { 'ckETH' => 1 }, :refund)
    expect(resumed.balances.values).to eq([19, 19])
    expect(resumed.allowances.values).to eq([5, 0])
    expect { resumed.reconcile('w', {}, :rejected) }.to raise_error(/resolved/)
  end

  %w[ckBTC ckETH].each do |asset|
    it "records fees and a single #{asset} burn" do
      job = described_class.new({ asset => 3 }, { asset => 10 }, { asset => 1 })
      options = { fee: 2, now: 1, expires_at: 3, id: 'a' }
      expect { job.approve(asset, **options, expected: 0) }.to raise_error(/conflict/)
      job.approve(asset, **options, expected: 1)
      job.submit(id: 'w', now: 2)
      job.reconcile('w', { asset => 42 }, :sent, external: 'synthetic')
      expect(job.balances[asset]).to eq(5)
      expect(job.allowances[asset]).to eq(0)
    end
  end

  it 'does not settle a partial or unidentifiable burn and can reconcile a rejection' do
    job = described_class.new({ 'ckBTC' => 3 }, { 'ckBTC' => 10 }, { 'ckBTC' => 0 })
    job.approve('ckBTC', expected: 0, fee: 1, now: 1, expires_at: 4, id: 'a')
    job.submit(id: 'w', now: 2)
    expect { job.reconcile('w', { 'ckBTC' => nil }, :sent, external: 'tx') }.to raise_error(RuntimeError)
    expect { job.reconcile('w', { 'ckBTC' => 0 }, :sent, external: '') }.to raise_error(RuntimeError)
    expect { job.reconcile('w', {}, :refund) }.to raise_error(RuntimeError)
    job.reconcile('w', {}, :rejected)
    expect(job.balances['ckBTC']).to eq(9)
    expect(job.allowances['ckBTC']).to eq(3)
  end
end
