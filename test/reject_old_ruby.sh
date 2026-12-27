#!/bin/sh
set -eu
ruby -v
if gem install --local --ignore-dependencies --no-document /pkg/ic_agent.gem > /tmp/install.log 2>&1; then
  echo 'Unexpected install on Ruby 3.3'
  exit 1
fi
cat /tmp/install.log
grep -Ei 'requires Ruby version >= 3\.4\.0' /tmp/install.log
