#!/usr/bin/env bash
# Runs every test_* function in tests/test_*.sh, each in its own subshell. Exit 1 if any fail.
set -uo pipefail
cd "$(dirname "$0")" >/dev/null || exit 1
pass=0; failed=0
for f in test_*.sh; do
  for t in $(bash -c "source ./lib.sh; source ./$f; declare -F" | awk '{print $3}' | grep '^test_'); do
    if out=$(bash -c "set -euo pipefail; source ./lib.sh; source ./$f; setup_sandbox; $t" 2>&1); then
      pass=$((pass+1)); echo "PASS $f $t"
    else
      failed=$((failed+1)); echo "FAIL $f $t"; echo "$out" | sed 's/^/    /' | tail -n 15
    fi
  done
done
echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
