#!/usr/bin/env bash
# Install into a new directory. Only use inputs verified in this job.
set -euo pipefail
dest=${1:?supply a new tool directory}
mode=${2:-runtime}
case $mode in
    runtime|proofs|kernel-only|compiler-only) mkdir "$dest" ;;
    sqlite-only) test -x "$dest/bin/bend" ;;
    *) echo "Unknown toolchain mode" >&2; exit 2 ;;
esac
dest=$(realpath "$dest")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
fetch() {
    curl --fail --location --silent --show-error --retry 3 "$1" -o "$2"
    echo "$3  $2" | sha256sum --check
}

if [[ $mode != sqlite-only ]]; then
    fetch https://github.com/bendlang/bend/releases/download/v2.0.41/bend-2.0.41-linux-x64.tar.gz bend.tar.gz \
        dd76436bd4f9fca944ca3a9afe5c4bfeb1d0049ec82186f174da470ffb73e25b
    tar --warning=no-unknown-keyword -xzf bend.tar.gz -C "$dest" --strip-components=1
    BEND_NO_TELEMETRY=1 "$dest/bin/bend" version | grep -Fx 'bend 2.0.41'
fi

if [[ $mode == runtime || $mode == proofs || $mode == sqlite-only ]]; then
    fetch https://www.sqlite.org/2025/sqlite-amalgamation-3500400.zip sqlite.zip \
        1d3049dd0f830a025a53105fc79fd2ab9431aea99e137809d064d8ee8356b032
    unzip -qj sqlite.zip
    clang -O0 -fPIC -shared sqlite3.c -o "$dest/libsqlite3.so.0" -lm -ldl -pthread
    clang -O0 shell.c "$dest/libsqlite3.so.0" -o "$dest/bin/sqlite3" -lm -ldl -pthread
    "$dest/bin/sqlite3" :memory: "select sqlite_version(),json_pretty('{}')" | grep -Fx '3.50.4|{}'
fi

if [[ $mode == proofs || $mode == kernel-only ]]; then
    fetch https://github.com/leanprover/lean4/releases/download/v4.34.0/lean-4.34.0-linux.tar.zst lean.tar.zst \
        caaa98356098c85dc0fcbbd28e1ec66f39eb6551829972b752ff20e1286b646b
    mkdir lean
    tar --zstd -xf lean.tar.zst -C lean --strip-components=1
    cp "$dest/bend2/bendtt.lean" .
    lean/bin/lean -c bendtt.c bendtt.lean
    lean/bin/leanc -O0 -o "$dest/bin/bendtt" bendtt.c
fi
