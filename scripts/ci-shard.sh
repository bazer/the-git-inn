#!/usr/bin/env bash
# Assign each Makefile suite to exactly one runner, including new suites.
set -euo pipefail
index=$1 count=$2
[[ $index =~ ^[0-9]+$ && $count =~ ^[1-9][0-9]*$ ]] && (( index < count )) || exit 2
suites=$(make --no-print-directory -s list-suites |
    awk -v index0="$index" -v count="$count" '(NR-1)%count==index0 {print}')
[[ -n $suites ]]
exec make -j4 -Otarget integration-cli CLI=./tests/git-inn INN_TEST_CLAIM_BATCH=2 \
    SUITES="${suites//$'\n'/ }"
