#!/usr/bin/env bash
# Run in a disposable checkout. Release builds never use CI compiler flags.
set -euo pipefail
export BEND_NO_TELEMETRY=1
source_js() {
    mkdir -p bin
    .tools/bin/bend src/main.bend -o bin/source.js
    ./tests/git-inn --help >/dev/null
}
case ${1:-} in
    proofs)
        bash tests/ci-shard.sh
        make test verify demo mutation ;;
    identity)
        CCC_OVERRIDE_OPTIONS='#O0' bash tests/version.sh .tools/bin/bend ci ;;
    native)
        [[ ! -e bin/git-inn ]] || { echo 'Use a fresh CI checkout' >&2; exit 1; }
        export CCC_OVERRIDE_OPTIONS='#O0'
        source_js & pid=$!
        make build
        wait "$pid"
        export INN_TEST_REFERENCE="$PWD/tests/git-inn"
        make -j4 -Otarget integration-native
        make check-package ;;
    source)
        source_js
        bash scripts/ci-shard.sh "$2" "$3" ;;
    *) echo 'Expected proofs, identity, native or source INDEX COUNT' >&2; exit 2 ;;
esac
