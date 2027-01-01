# frozen_string_literal: true

RSpec.describe 'Large service tables' do
  it 'compiles a concurrent cold miss only once without sharing actor state' do
    did = (' ' * 43_001) + 'service : { large_read : () -> (nat) query }'
    expect(IcAgent::Ast::Compiler).to receive(:compile).with(did).once.and_call_original
    actors = Array.new(8) { Thread.new { IcAgent::Canister.new(nil, 'aaaaa-aa', did) } }.map(&:value)
    expect(actors.uniq.size).to eq(8)
    expect(actors).to all(respond_to(:large_read))
  end
end
