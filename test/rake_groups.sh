#!/usr/bin/env bash
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Raw RSpec output must stay private, even if a regression involves an identity.
for group in unit compatibility conformance; do
  if ! bundle exec rake "test:$group" > "$work/group" 2>&1; then
    echo "FAIL: test:$group"
    exit 1
  fi
  echo "PASS: test:$group"
  if [[ "$group" != conformance ]]; then
    grep -E '^[1-9][0-9]* examples?, 0 failures?$' "$work/group"
  fi
done

echo "RSpec.describe('gate') { it('fails') { expect(1).to eq(2) } }" > "$work/gate_spec.rb"
reject() {
  local summary=$1
  shift
  local status=0
  bundle exec rspec "$@" "$work/gate_spec.rb" > "$work/result" 2>&1 || status=$?
  test "$status" -eq 1
  grep -Fx "$summary" "$work/result"
  echo "PASS: rejected with exit $status"
}
reject '0 examples, 0 failures' --example never_matching_group
reject '1 example, 1 failure'
