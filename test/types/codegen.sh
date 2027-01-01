#!/usr/bin/env bash
set -euo pipefail
project=$(mktemp -d)
trap 'rm -rf "$project"' EXIT
cp -R sig "$project/sig"
echo 'service : { read : (nat) -> (text) query; store : (nat) -> () }' > "$project/service.did"
bundle exec ruby exe/ic-agent generate "$project/service.did" --name SampleClient --output "$project/sig"
bundle exec ruby exe/ic-agent generate "$project/service.did" --name SampleClient --output "$project/sig" --check
cd "$project"
printf "target :sample do\n  signature 'sig'\n  check 'caller.rb'\nend\n" >Steepfile
printf '# @type var client: SampleClient\nclient = (_ = nil)\nclient.read(1)\nclient.submit_store(1, recovery_store: nil)\nclient.submit_update(:store, 1, recovery_store: nil)\nclient.async_read(1, pool: IcAgent::QueryPool.new)\n' >caller.rb
steep check -j1
echo 'client.read("invalid")' >>caller.rb
if steep check -j1 >negative.log 2>&1; then exit 1; fi
grep 'Ruby::ArgumentTypeMismatch' negative.log
