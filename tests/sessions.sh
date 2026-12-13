#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed server.git
"$cli" init >/dev/null
"$cli" repo add backend >/dev/null
for room in c1 c2; do
    git clone -q server.git "$room"
    "$cli" checkout add backend "$room" >/dev/null
done

private() {
    local secret
    while read -r secret; do
        if grep -qF "$secret" "$@"; then fail "credential in output"; fi
    done < <(sql 'SELECT token FROM leases')
    jq -e 'all(.. | objects; has("token") | not)' "$@" >/dev/null
}

CODEX_THREAD_ID= expect_error 2 usage book demo
expect_error 2 usage book demo --session a --session b
expect_error 2 usage book demo --token unused
"$cli" book 'one task' >first &
p=$!
"$cli" book 'one task' >second
wait "$p"
cmp first second
private first second
jq -e --arg dir "$tmp/c1" '.checkout=="c1" and .path==$dir and .state=="claimed"' first >/dev/null
[[ $(sql 'SELECT group_concat(kind) FROM events') == claim_started,claimed ]]
[[ $(sql 'SELECT count(*) FROM sessions') == 1 ]]
[[ $(sql 'PRAGMA user_version') == 4 ]]
expect_error 3 session_conflict book other
expect_error 3 session_conflict book 'one task' --repo another
"$cli" repo add another >/dev/null
expect_error 2 repo_required book demo --session other
"$cli" book demo --repo backend --session other >/dev/null
"$cli" book demo --session other >lost
private lost
jq -e '.checkout=="c2" and .owner=="other"' lost >/dev/null
[[ $(sql 'SELECT count(*) FROM leases') == 2 ]]
legacy_return() {
    local token
    token=$(sql "SELECT token FROM leases WHERE checkout='$1'")
    "$cli" release "$1" --owner "$2" --token "$token" >/dev/null
}
legacy_return c2 other
legacy_return c1 thread
[[ $(sql 'SELECT count(*) FROM sessions') == 0 ]]
sql "CREATE TRIGGER stop BEFORE INSERT ON sessions BEGIN SELECT RAISE(ABORT,'stop'); END"
expect_error 1 sqlite_error book rollback --repo backend
[[ $(sql 'SELECT count(*) FROM leases') == 0 ]]
sql 'DROP TRIGGER stop'
git -C c1 config remote.origin.uploadpack false
expect_error 4 claim_blocked book offline --repo backend
private err
expect_error 4 session_pending book offline
private err
[[ $(sql 'SELECT checkout FROM leases') == c1 ]]
git -C c1 config --unset remote.origin.uploadpack
legacy_return c1 thread
echo 'PASS private binding, racing book, lost response, rollback and blocked claim'
