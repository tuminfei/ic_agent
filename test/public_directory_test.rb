# frozen_string_literal: true

require 'tmpdir'
require 'json'
require 'open3'
require 'fileutils'

Dir.mktmpdir do |dir|
  data = JSON.parse(File.read('docs/protocol/public-canisters-1.9.json'))
  file = File.join(dir, 'snapshot.json')
  FileUtils.cp(Dir['lib/ic_agent/public_canisters/registry/*.did'], dir)
  check = lambda do |expected|
    File.write(file, JSON.generate(data))
    out, status = Open3.capture2(RbConfig.ruby, 'bin/public-canister-diff', file, dir)
    abort out unless status.exitstatus == (expected.zero? ? 0 : 1) && JSON.parse(out)['changes'].size == expected
  end
  check.call(0)
  original = data.fetch('test_deployments')
  data['test_deployments'] = {}
  check.call(original.size)
  data['test_deployments'] = original
  assets = data['categories']['assets'].values.flatten
  abort unless assets.size == 18 && assets.count { |a| a['erc20_contract'] } == 12
  assets.first['ledger'] = 'changed'
  data['categories']['rpc'].delete('evm')
  data['categories']['rpc']['extra'] = {}
  File.open(File.join(dir, 'ckbtc.did'), 'ab') { |f| f.write("\n") }
  File.delete(File.join(dir, 'index.did'))
  check.call(5)
  File.write(File.join(dir, 'unexpected.did'), 'service : {}')
  check.call(6)
end
puts 'PASS directory, contracts, DID bytes and drift'
