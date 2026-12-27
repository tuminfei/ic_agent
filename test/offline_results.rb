# frozen_string_literal: true

# Only retain identifiers and outcomes. RSpec failure messages can contain
# signed envelopes and other values which should not become CI artifacts.
module OfflineResults
  BASELINE = {
    'spec/compatibility/legacy_spec.rb' => 7,
    'spec/ic_agent/agent_spec.rb' => 3,
    'spec/ic_agent/candid_spec.rb' => 26,
    'spec/ic_agent/canister_spec.rb' => 2,
    'spec/ic_agent/common/cycles_wallet_spec.rb' => 1,
    'spec/ic_agent/common/ledger_spec.rb' => 3,
    'spec/ic_agent/common/management_spec.rb' => 1,
    'spec/ic_agent/identity_spec.rb' => 3,
    'spec/ic_agent/nft_canister_spec.rb' => 2,
    'spec/ic_agent/system_state_spec.rb' => 5,
    'spec/ic_agent/utils_spec.rb' => 1,
    'spec/version_spec.rb' => 1
  }.freeze
  FOCUSED = BASELINE.keys.grep(%r{/compatibility/|/(identity|utils)_spec\.rb$}).freeze

  def self.validate!(report, paths, seed)
    raise 'Seed mismatch' unless report.fetch('seed') == seed
    raise 'Network audit missing or failed' unless report.fetch('offline') == true

    examples = report.fetch('examples')
    raise 'Empty run' if examples.empty?
    counts = Hash.new(0)
    ids = examples.map do |id, status|
      raise "Non-passing example: #{id}" unless status == 'passed'

      id = id.sub(%r{\A\./}, '')
      counts[id.split('[').first] += 1
      id
    end
    raise 'Duplicate example IDs' unless ids.uniq.size == ids.size
    paths.each do |path|
      minimum = BASELINE.fetch(path, 1)
      raise "Missing examples in #{path}" if counts[path] < minimum
    end
    ids.sort
  end

  def self.compare!(focused, first, second)
    raise 'Different example sets between seeds' unless first == second
    raise 'Focused examples absent from full run' unless (focused - first).empty?
  end
end
