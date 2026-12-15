#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed server.git
for room in c1 c2; do
    git clone -q server.git "$room"
    register_room "$room" --repo backend --sync both
done

private() {
    local secret
    while read -r secret; do
        if grep -qF "$secret" "$@"; then fail "credential in output"; fi
    done < <(sql 'SELECT token FROM leases')
    jq -e 'all(.. | objects; has("token") | not)' "$@" >/dev/null
}

schema=$(sql "PRAGMA user_version")
CODEX_THREAD_ID= expect_error 2 usage book demo
expect_error 2 usage book demo --session a --session b
"$cli" book 'one task' >first &
p=$!
"$cli" book 'one task' >second
wait "$p"
cmp first second
private first second
jq -e --arg dir "$tmp/c1" '.checkout=="c1" and .path==$dir and .state=="claimed"' first >/dev/null
[[ $(sql 'SELECT group_concat(kind) FROM events') == claim_started,claimed ]]
[[ $(sql 'SELECT count(*) FROM sessions') == 1 ]]
[[ $(sql 'PRAGMA user_version') == "$schema" ]]
expect_error 3 session_conflict book other
expect_error 3 session_conflict book 'one task' --repo another
repository another
register_room another --repo another --sync none
"$cli" pool --json >inventory
expect_error 2 repo_required book demo --session other
expect_error 2 repo_required pool set-sync none --dry-run
"$cli" book demo --repo backend --session other >/dev/null
"$cli" book demo --session other >lost
private lost
jq -e '.checkout=="c2" and .owner=="other"' lost >/dev/null
[[ $(sql 'SELECT count(*) FROM leases') == 2 ]]
CODEX_THREAD_ID= "$cli" status --fast | jq -e 'map(select(.status=="claimed") | .checkout)==["c1","c2"]' >/dev/null
"$cli" room --json | jq -e '.checkout=="c1"' >/dev/null
"$cli" room --session other --json | jq -e '.checkout=="c2"' >/dev/null
"$cli" pool --json | cmp inventory -
"$cli" leave --session other >/dev/null
"$cli" leave >/dev/null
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
"$cli" retry >/dev/null
"$cli" leave >/dev/null
echo 'PASS private binding, racing book, lost response, rollback and blocked claim'

expect_error 3 no_session resume
"$cli" book work --repo backend >work
git -C c1 switch -qc topic
git -C c1 config remote.origin.uploadpack false
sql 'UPDATE leases SET updated_at=1'
(cd c1 && unset REPO_POOL && "$cli" resume) >resumed
private resumed
jq -e --slurpfile old work '.branch=="topic" and .state=="claimed" and .task=="work" and
    .reservation_id==$old[0].reservation_id and .claimed_at==$old[0].claimed_at' resumed >/dev/null
[[ $(sql 'SELECT updated_at FROM leases') -gt 1 ]]
(cd pool && unset REPO_POOL && "$cli" resume) >/dev/null
repository separate
"$cli" --pool other pool register separate --repo backend --sync none >/dev/null
expect_error 3 no_session --pool other resume
expect_error 2 usage resume --repo another
sql "UPDATE sessions SET token='different'"
expect_error 3 session_changed resume
private err
sql 'UPDATE sessions SET token=(SELECT token FROM leases)'
[[ $(sql "SELECT count(*) FROM events WHERE kind='heartbeat'") == 2 ]]
git -C c1 config --unset remote.origin.uploadpack
echo 'PASS discovery, stale heartbeat, branch, credential and pool checks'

git -C c1 commit --allow-empty -qm saved
topic=$(git -C c1 rev-parse HEAD)
sql "UPDATE sessions SET owner='wrong'"
expect_error 3 session_changed leave
sql 'UPDATE sessions SET owner=session'
"$cli" leave >returned
jq -e '.checkout=="c1" and .status=="free"' returned >/dev/null
[[ $(git -C c1 rev-parse topic) == "$topic" && $(git -C c1 branch --show-current) == main ]]
[[ $(sql 'SELECT count(*) FROM sessions') == 0 ]]
"$cli" book next --repo backend --session next >/dev/null
expect_error 3 no_session leave
expect_error 3 no_session resume
echo preserve >c1/untracked
expect_error 4 release_blocked leave --session next
private err
[[ $(sql 'SELECT error FROM leases') == dirty_checkout && $(cat c1/untracked) == preserve ]]
expect_error 4 session_pending resume --session next
expect_error 4 session_pending leave --session next
[[ $(sql 'SELECT session FROM sessions') == next ]]
mv c1/untracked saved
echo 'PASS clean leave, retained work and lease, and late commands'

git -C c1 config remote.origin.uploadpack false
expect_error 4 release_blocked retry --session next
private err
[[ $(sql 'SELECT error FROM leases') == fetch_failed ]]
git -C c1 config --unset remote.origin.uploadpack
"$cli" retry --session next | jq -e '.status=="free"' >/dev/null
git -C c1 config remote.origin.uploadpack false
expect_error 4 claim_blocked book stopped --repo backend
expect_error 3 no_session retry --session next
expect_error 4 claim_blocked retry
private err
git -C c1 config --unset remote.origin.uploadpack
"$cli" retry >recovered
private recovered
jq -e '.state=="claimed" and .task=="stopped"' recovered >/dev/null
expect_error 3 nothing_pending retry
"$cli" leave >/dev/null
echo 'PASS failed and successful retry, late retry and idle claim'

# Kill only the CLI. Its upload-pack and Git fetch must continue to exclude
# other attempts, even though the SQLite checkout lock has been released.
export BARRIER="$tmp" PATH="$tmp:$PATH"
cat >paused-upload-pack <<'SH'
#!/bin/sh
touch "$BARRIER/ready"
for i in $(seq 1 1200); do
    if [ -e "$BARRIER/go" ]; then exec git-upload-pack "$@"; fi
    sleep 0.05
done
exit 1
SH
chmod +x paused-upload-pack
git -C c1 config remote.origin.uploadpack paused-upload-pack
wait_ready() {
    for i in {1..600}; do
        if [[ -f ready ]]; then return; fi
        sleep 0.05
    done
    fail "fetch never started"
}
interrupt() {
    local pid id
    rm -f ready go
    "$cli" "$@" >pending 2>pending.err &
    pid=$!
    wait_ready
    id=$(sql 'SELECT reservation_id FROM sessions')
    expect_error 3 busy retry
    kill -KILL "$pid"
    wait "$pid" 2>/dev/null || [[ $? == 137 ]]
    expect_error 3 busy retry
    [[ $(sql 'SELECT reservation_id FROM leases') == "$id" ]]
    touch go
    flock -w 15 c1/.git/repo-pool-bend.db true
    rm -f ready go
    "$cli" retry >completed &
    pid=$!
    wait_ready
    expect_error 3 busy retry
    touch go
    wait "$pid"
    private completed
}
interrupt book crash --repo backend
jq -e '.state=="claimed" and .task=="crash"' completed >/dev/null
interrupt leave
jq -e '.status=="free"' completed >/dev/null
[[ $(sql 'SELECT count(*) FROM sessions') == 0 ]]
echo 'PASS process death during both operations, orphan exclusion and competing retries'
