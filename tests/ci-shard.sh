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

# The native runner starts the JS reference and the test suites together.
# A failed emission must block the comparison even with stale output on disk.
cat >compiler <<'SH'
#!/bin/bash
set -eu
[[ $1 == src/main.bend && $2 == -o && $3 == bin/source.js ]]
echo built >>builds
echo current >"$3"
SH
cat >tests/git-inn <<'SH'
#!/bin/bash
[[ $1 == --help && $(<bin/source.js) == current ]]
SH
cat >tests/views.sh <<'SH'
set -eu
[[ $INN_TEST_REFERENCE == "$PWD/tests/git-inn" ]]
"$INN_TEST_REFERENCE" --help
echo checked >>comparisons
SH
chmod +x compiler tests/git-inn
make -s -j4 ci-reference integration-cli SUITES=views BEND=./compiler
if make -s -j4 ci-reference integration-cli SUITES=views BEND=false >log 2>&1; then
    echo 'A failed reference build passed' >&2
    exit 1
fi
[[ $(<builds) == built && $(<comparisons) == checked ]]
echo 'PASS native view comparison requires a fresh reference'
