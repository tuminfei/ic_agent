#!/usr/bin/env bash
set -euo pipefail
unset IC_NEGATIVE_TYPES
steep check -j1
log=$(mktemp)
trap 'rm -f "$log"' EXIT
if IC_NEGATIVE_TYPES=1 steep check -j1 >"$log" 2>&1; then
  echo 'Invalid argument unexpectedly accepted'
  exit 1
fi
cat "$log"
grep -q 'test/types/invalid.rb:5:' "$log"
grep -q 'Ruby::ArgumentTypeMismatch' "$log"
test "$(grep -c 'Diagnostic ID:' "$log")" -eq 1
