#!/usr/bin/env bash
# Exercise the real test dispatcher with a newly registered suite.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
runner=$PWD/scripts/ci-shard.sh
cp Makefile "$tmp"
cd "$tmp"
mkdir tests src
sed -i 's/^SUITES :=.*/SUITES := one two three four added/' Makefile
for suite in one two three four added; do
    echo 'basename "$0" .sh >> executed' >"tests/$suite.sh"
done
make -s list-suites | sort >expected
for count in 3 4; do
    : >executed
    for ((index = 0; index < count; index++)); do
        bash "$runner" "$index" "$count"
    done
    sort executed | cmp expected -
done
echo 'exit 1' >> tests/added.sh
if bash "$runner" 0 4 >log 2>&1; then
    echo 'A failing new suite passed' >&2
    exit 1
fi
grep -q check-added log
echo 'PASS new suite ran once and its failure reached the job'
