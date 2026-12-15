#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository c1
repository 'tree №2'
expect_error 2 usage --pool "$REPO_POOL" pool register c1 --repo backend --sync rebase
expect_error 2 usage --pool "$REPO_POOL" pool register c1 --repo backend --base-branch HEAD
register_room c1 --repo backend --sync none
register_room c1
chmod 755 "$REPO_POOL/.repo-pool-bend"
expect_error 2 usage status
chmod 700 "$REPO_POOL/.repo-pool-bend"
register_room 'tree №2' --name c2
ln -s c1 alias
register_room alias --name c1
expect_error 2 checkout_exists pool register alias --name duplicate
[[ $(sql 'SELECT count(*) FROM checkouts') == 2 ]]
expect_error 3 checkout_registered --pool other pool register c1 --repo backend --sync none
repository taken
touch taken/.git/repo-pool.owner.json
expect_error 2 usage pool register taken
git -C taken worktree add --quiet -b linked ../linked
expect_error 2 usage pool register linked
[[ $(sql 'PRAGMA journal_mode') == wal && $(stat -c %a "$REPO_POOL/.repo-pool-bend") == 700 ]]
echo 'PASS registration, canonical paths and pool exclusivity'

# Force automatic selection of the Unicode path without specifying a room.
touch c1/untracked
export CODEX_THREAD_ID='renée'
task=$'Read "quotes" and \047SQL\047\nnew line — café'
"$cli" book "$task" >claim
id=$(jq -er '.reservation_id' claim)
jq -e --arg task "$task" '.checkout=="c2" and .task==$task and .state=="claimed" and .owner=="renée" and (has("token")|not)' claim >/dev/null
"$cli" status --json | jq -e '.[1].status=="claimed" and (.[1].lease|has("token")|not) and .[1].stale==false' >/dev/null
expect_error 3 no_session resume --session other
expect_error 3 no_session leave --session other
expect_error 3 no_checkout book other --session other
[[ $(sql 'SELECT count(*) FROM events') == 2 ]]
sql 'UPDATE leases SET updated_at=updated_at-7200000'
"$cli" status | jq -e '.[1].stale and .[1].status=="claimed"' >/dev/null
"$cli" resume | jq -e --arg id "$id" '.reservation_id==$id and (has("token")|not)' >/dev/null
"$cli" history --details --include-heartbeats | jq -e 'map(.event)==["heartbeat","claimed","claim_started"] and all(.[]; has("token")|not)' >/dev/null
"$cli" history c2 --limit 1 | jq -e '.[0].event=="claimed"' >/dev/null
echo 'PASS persisted lease, credentials, heartbeat and filtered history'

printf 'keep' >'tree №2/work.txt'
expect_error 4 release_blocked leave
[[ $(cat 'tree №2/work.txt') == keep ]]
"$cli" status | jq -e '.[1].lease.operation=="release" and .[1].status=="blocked" and .[1].note=="dirty_checkout"' >/dev/null
expect_error 4 session_pending resume
git -C 'tree №2' switch -q -c work
git -C 'tree №2' add work.txt
git -C 'tree №2' commit -qm saved
"$cli" retry | jq -e '.status=="free"' >/dev/null
[[ $(git -C 'tree №2' branch --show-current) == main && $(git -C 'tree №2' show work:work.txt) == keep ]]
"$cli" book fallback --session next >claim
jq -e --arg id "$id" '.checkout=="c2" and .reservation_id!=$id' claim >/dev/null
expect_error 3 no_session leave
"$cli" leave --session next >/dev/null
rm c1/untracked
touch c1/.git/MERGE_HEAD
"$cli" status | jq -e '.[0].note=="git_in_progress" and .[0].lease==null' >/dev/null
rm c1/.git/MERGE_HEAD
echo 'PASS dirty checkout, auto fallback, blocked release and preserved work branch'

# A clean porcelain status can still hide a local file that Git would overwrite.
printf 'tracked' >c1/notes
git -C c1 add notes
git -C c1 commit -qm base
"$cli" book ignored >/dev/null
git -C c1 switch -qc private
git -C c1 rm -q notes
echo notes >c1/.gitignore
git -C c1 add .gitignore
git -C c1 commit -qm private
printf 'local' >c1/notes
expect_error 4 release_blocked leave
[[ $(cat c1/notes) == local && $(git -C c1 branch --show-current) == private ]]
mv c1/notes saved
"$cli" retry >/dev/null
[[ $(cat c1/notes) == tracked ]]
echo 'PASS ignored file survives conflicting branch switch'

before=$(sql 'SELECT count(*) FROM events')
sql "CREATE TRIGGER reject_event BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT,'forced'); END;"
# SQLite also reports the aborted step during finalization. The original
# diagnostic survives and the checkout can be locked again immediately.
expect_error 1 sqlite_error book rollback
jq -e '.error.message | startswith("SQLite failed")' err >/dev/null
sqlite3 c1/.git/repo-pool-bend.db 'BEGIN IMMEDIATE; ROLLBACK;'
sql 'DROP TRIGGER reject_event'
[[ $(sql 'SELECT count(*) FROM leases') == 0 && $(sql 'SELECT count(*) FROM events') == "$before" ]]
"$cli" book rollback >/dev/null
git -C c1 switch -qc feature
sql "CREATE TRIGGER reject_release BEFORE INSERT ON events WHEN NEW.kind='released' BEGIN SELECT RAISE(ABORT,'forced'); END;"
expect_error 1 sqlite_error leave
sql 'DROP TRIGGER reject_release'
[[ $(git -C c1 branch --show-current) == main && $(sql 'SELECT state FROM leases') == releasing ]]
"$cli" retry | jq -e '.status=="free"' >/dev/null
echo 'PASS event failure rolls back lease changes before and after Git'

# Leave only one ready room for the eight independent sessions.
touch 'tree №2/untracked'
before=$(sql 'SELECT count(*) FROM events')
# Every source process compiles the application. Constrain simultaneous
# compilations on small runners while keeping all eight claim attempts.
batch=${INN_TEST_CLAIM_BATCH:-8}
case "$batch" in
    2|4|8) ;;
    *) fail "INN_TEST_CLAIM_BATCH must be 2, 4 or 8" ;;
esac
wins=0
for ((first=1; first<=8; first+=batch)); do
    for ((i=first; i<first+batch; i++)); do
        "$cli" book race --session "racer$i" >"out$i" 2>"err$i" &
        pids[i]=$!
    done
    for ((i=first; i<first+batch; i++)); do
        rc=0
        wait "${pids[i]}" || rc=$?
        case $rc in
            0) winner=$i; ((wins+=1)) ;;
            3) jq -e '.error.code=="busy" or .error.code=="no_checkout"' "err$i" >/dev/null ;;
            *) fail "claim race exit $rc" ;;
        esac
    done
done
[[ $wins == 1 && $(sql 'SELECT count(*) FROM leases') == 1 && $(sql 'SELECT count(*) FROM events') == $((before+2)) ]]
"$cli" leave --session "racer$winner" >/dev/null
rm 'tree №2/untracked'
echo "PASS eight claim attempts in batches of $batch, one winner and one pair of events"

# Pause or fail the second status call, after the claim_started commit.
export REAL_GIT=$(command -v git)
mkdir shim
cat >shim/git <<'GIT'
#!/bin/sh
if [ "$3" = status ] && [ -n "${BARRIER:-}" ]; then
    if [ -e "$BARRIER/first" ]; then
        touch "$BARRIER/reached"
        if [ -e "$BARRIER/reject" ]; then exit 1; fi
        n=0
        while [ ! -e "$BARRIER/resume" ] && [ "$n" -lt 250 ]; do
            n=$((n+1))
            sleep 0.05
        done
        touch "$BARRIER/finished"
        exit 1
    fi
    touch "$BARRIER/first"
fi
exec "$REAL_GIT" "$@"
GIT
chmod +x shim/git
export PATH="$tmp/shim:$PATH"
mkdir reject
touch reject/reject
BARRIER="$tmp/reject" expect_error 4 claim_blocked book failed
id=$(jq -er '.error.details.reservation.reservation_id' err)
"$cli" status | jq -e '.[0].status=="blocked" and .[1].status=="free"' >/dev/null
expect_error 3 session_conflict book different
"$cli" retry | jq -e --arg id "$id" '.reservation_id==$id and .state=="claimed"' >/dev/null
"$cli" leave >/dev/null
echo 'PASS a failed sync retains exactly one claim and supports recovery'

wait_file() {
    for attempt in {1..250}; do
        if [[ -f $1 ]]; then return 0; fi
        sleep 0.05
    done
    fail "timeout waiting for $1"
}
mkdir pause
BARRIER="$tmp/pause" "$cli" book interrupted >pending 2>pending.err &
pid=$!
wait_file pause/reached
[[ $(sql "SELECT state FROM leases WHERE checkout='c1'") == claiming ]]
# Start both contenders together so two source compilations do not run
# serially inside the paused Git operation's timeout.
expect_error 3 busy retry &
locked=$!
"$cli" book concurrent --session sibling | jq -e '.checkout=="c2"' >/dev/null
wait "$locked"
kill -KILL "$pid"
wait "$pid" 2>/dev/null || [[ $? == 137 ]]
touch pause/resume
wait_file pause/finished
"$cli" status --json >state
jq -e '.[0].status=="claiming" and (.[0].lease|has("token")|not)' state >/dev/null
id=$(jq -er '.[0].lease.reservation_id' state)
"$cli" retry | jq -e --arg id "$id" '.reservation_id==$id and .state=="claimed"' >/dev/null
"$cli" leave >/dev/null
"$cli" leave --session sibling >/dev/null
echo 'PASS checkout lock, independent progress, process death and resume'

# Existing pools can contain repositories without registered rooms.
sql "INSERT INTO repositories(name,base_branch) VALUES('frontend','main')"
expect_error 2 repo_required book ambiguous
expect_error 3 no_checkout book empty --repo frontend
"$cli" status --repo frontend | jq -e 'length==0' >/dev/null
[[ $(sql 'PRAGMA integrity_check') == ok && -z $(sql 'PRAGMA foreign_key_check') ]]
sql 'PRAGMA user_version=9'
expect_error 2 schema_version status
echo 'PASS multiple repositories, integrity and unknown schema'

# Recreate the stage 2 schema around an existing reservation, including its
# original token and events. Opening the pool twice must be safe.
export REPO_POOL="$tmp/legacy"
db="$REPO_POOL/.repo-pool-bend/pool.db"
repository local1
register_room local1 --repo old --sync none
"$cli" book before >/dev/null
sql 'BEGIN;
DROP TABLE imports;
ALTER TABLE settings DROP COLUMN time_zone;
ALTER TABLE events DROP COLUMN source_id;
ALTER TABLE events DROP COLUMN source_json;
ALTER TABLE repositories DROP COLUMN remote;
ALTER TABLE repositories DROP COLUMN remote_identity;
ALTER TABLE repositories DROP COLUMN sync_mode;
ALTER TABLE leases DROP COLUMN error;
ALTER TABLE leases DROP COLUMN pulled_at;
ALTER TABLE events DROP COLUMN error;
ALTER TABLE events DROP COLUMN head;
PRAGMA user_version=1;
COMMIT;'
"$cli" status | jq -e '.[0].status=="claimed" and .[0].git.sync_mode=="none" and .[0].lease.pulled_at==null' >/dev/null
"$cli" status | jq -e '.[0].git.sync_mode=="none"' >/dev/null
"$cli" leave >/dev/null
[[ $(sql 'PRAGMA user_version') == 5 && $(sql 'SELECT count(*) FROM events') == 4 ]]
echo 'PASS v1 migration preserves local-only behavior, credentials and history'
