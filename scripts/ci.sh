#!/usr/bin/env bash
# Run in a disposable checkout. Release builds never use CI compiler flags.
set -euo pipefail
export BEND_NO_TELEMETRY=1
compile_runtime() {
    # Build only the requested runtime alongside the pinned SQLite build.
    mkdir -p bin
    local jobs=() result=0 pid
    if [[ ${INN_BUILD_SQLITE:-} == 1 ]]; then
        /usr/bin/time -f 'sqlite setup %e s, max RSS %M KiB' bash scripts/ci-tools.sh .tools sqlite-only &
        jobs+=("$!")
    fi
    if [[ $1 == native ]]; then
        make build &
    else
        .tools/bin/bend src/main.bend -o bin/source.js &
    fi
    jobs+=("$!")
    for pid in "${jobs[@]}"; do wait "$pid" || result=1; done
    (( result == 0 ))
    if [[ ${INN_BUILD_SQLITE:-} == 1 ]]; then
        export BEND_LIBSQLITE="$PWD/.tools/libsqlite3.so.0"
    fi
    if [[ $1 == source ]]; then ./tests/git-inn --help >/dev/null; fi
}
case ${1:-} in
    proofs)
        bash tests/ci-shard.sh
        make test verify demo mutation ;;
    identity)
        make check-source-cache
        bash tests/version.sh .tools/bin/bend source ;;
    archive)
        CCC_OVERRIDE_OPTIONS='#O0' bash tests/version.sh .tools/bin/bend archive ;;
    native-build)
        [[ ! -e bin/git-inn ]] || { echo 'Use a fresh CI checkout' >&2; exit 1; }
        export CCC_OVERRIDE_OPTIONS='#O0'
        compile_runtime native
        bash tests/install.sh
        make check-package ;;
    native|experiments)
        # Test the exact binary that passed packaging, including on reruns.
        sh scripts/identity.sh .tools/bin/bend | cmp bin/identity -
        details=$(bin/git-inn --version --details)
        [[ $details == "$(cat bin/identity)
schema 5" ]]
        if [[ $1 == experiments ]]; then
            # Keep both experimental builds outside the installation and
            # reuse the packaged CLI for MCP fixture setup and recovery.
            CCC_OVERRIDE_OPTIONS='#O0' make -j2 -Otarget check-cli-probe build-mcp
            python3 tests/mcp.py
        else
            make -j4 -Otarget ci-reference integration-cli CLI=./bin/git-inn
            python3 tests/docs.py ./bin/git-inn
        fi ;;
    source)
        compile_runtime source
        bash scripts/ci-shard.sh "$2" "$3" ;;
    *) echo 'Expected proofs, identity, archive, native-build, native, experiments or source INDEX COUNT' >&2; exit 2 ;;
esac
