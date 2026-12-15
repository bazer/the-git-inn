#!/usr/bin/env bash
# Black-box tests. All Git repositories, SQLite files and process barriers
# belong to this invocation. Never infer the pool from the user's session.
cli=$(realpath "${1:-./git-inn}")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/git inn.XXXXXXXX")
tmp=$(realpath "$tmp")
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
unset GIT_INN_SESSION REPO_POOL_OWNER
for variable in "${!GIT_@}"; do unset "$variable"; done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_ALLOW_PROTOCOL=file
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
export REPO_POOL="$tmp/pool" CODEX_THREAD_ID=thread
db="$REPO_POOL/.repo-pool-bend/pool.db"

fail() { echo "FAIL line ${BASH_LINENO[0]}: $*" >&2; exit 1; }
expect_error() {
    local expected=$1 code=$2 rc=0
    shift 2
    "$cli" "$@" --json >out 2>err || rc=$?
    [[ $rc == "$expected" && ! -s out ]] || fail "$1 expected exit $expected, got $rc"
    jq -e --arg code "$code" '.error.code == $code' err >/dev/null || fail "expected $code"
}
sql() { sqlite3 -batch -bail "$db" "$1"; }
repository() {
    git init --quiet -b main "$1"
    git -C "$1" commit --quiet --allow-empty -m initial
}

# Use an explicit destination even for the first registration.
register_room() {
    "$cli" --pool "$REPO_POOL" pool register "$@" >/dev/null
}
