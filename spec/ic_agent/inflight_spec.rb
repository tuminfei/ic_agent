# frozen_string_literal: true

require 'spec_helper'
require_relative '../../test/pocketic/inflight'

RSpec.describe InflightExperiment::Flights do
  let(:flights) { described_class.new }

  it 'shares only concurrent reads, separates targets, and isolates follower cancellation' do
    entered = Queue.new
    release = Queue.new
    leader = Thread.new { flights.fetch(:a, nil) { entered << true; release.pop; 'proof'.b } }
    entered.pop
    expect(flights.fetch(:b, nil) { 'other'.b }).to eq('other')
    expect { flights.fetch(:a, -> { raise IcAgent::TimeoutError }) { raise 'unexpected' } }.to raise_error(IcAgent::TimeoutError)
    waiting = Queue.new
    follower = Thread.new { flights.fetch(:a, -> { waiting << true }) { raise 'duplicate read' } }
    waiting.pop
    release << true
    expect(follower.value).to equal(leader.value)
    expect(leader.value).to be_frozen
    expect(flights.fetch(:a, nil) { 'rotated'.b }).to eq('rotated')
  ensure
    release << true
    leader&.join
    follower&.join
  end

  it 'releases a failed leader slot even with the default Timeout exception' do
    expect { Timeout.timeout(0.05) { flights.fetch(:a, nil) { sleep 5 } } }.to raise_error(Timeout::Error)
    expect(Timeout.timeout(1) { flights.fetch(:a, nil) { 'ok'.b } }).to eq('ok')
  end
end
