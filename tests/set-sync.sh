#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed server.git
"$cli" pool create server.git 2 --repo backend --sync both >/dev/null
sql "UPDATE repositories SET sync_mode='ff-only'"
"$cli" pool expand to 2 --repo backend --json | jq -e '.sync_mode=="both" and .added==[]' >/dev/null
a="$REPO_POOL/repo-0"
b="$REPO_POOL/repo-1"
repository local
"$cli" pool register local --repo local --sync none >/dev/null
"$cli" book other --repo local --session other >/dev/null
expect_error 3 repo_busy pool set-sync --repo local both
"$cli" leave --session other >/dev/null
expect_error 2 source_unbound pool set-sync --repo local on-book
"$cli" book other --repo local --session other >/dev/null
policy() { "$cli" pool set-sync --repo backend "$@"; }
mode() { sql "SELECT sync_mode FROM repositories WHERE name='backend'"; }
preserved() {
    sql 'SELECT name,base_branch,remote,remote_identity FROM repositories ORDER BY name;
         SELECT * FROM checkouts; SELECT * FROM events; SELECT * FROM leases; SELECT * FROM sessions;'
    for room in "$a" "$b"; do
        git -C "$room" show-ref
        git -C "$room" symbolic-ref HEAD
        sha256sum "$room/.git/repo-pool-bend.db"
    done
}

# Restore the old two-policy constraint. Preview must not commit an upgrade.
sql "ALTER TABLE repositories RENAME COLUMN sync_mode TO saved;
     ALTER TABLE repositories ADD COLUMN sync_mode TEXT NOT NULL DEFAULT 'none' CHECK(sync_mode IN ('none','ff-only'));
     UPDATE repositories SET sync_mode=saved;
     ALTER TABLE repositories DROP COLUMN saved;
     PRAGMA user_version=4;"
git -C "$b" switch -qc topic
echo preserve >"$b/work"
preserved >before
registry() {
    sql "PRAGMA user_version; SELECT sql FROM sqlite_schema WHERE name='repositories';
         SELECT * FROM repositories ORDER BY name;"
}
registry >v4
reject_policy() {
    local status=$1 code=$2
    shift 2
    expect_error "$status" "$code" pool set-sync "$@"
    registry | cmp v4 -
}
reject_policy 2 usage
reject_policy 2 usage --repo backend
reject_policy 2 usage --repo backend both extra
reject_policy 2 usage --repo backend both --table
reject_policy 2 usage --repo backend --sync on-book
reject_policy 2 usage --repo backend invalid
reject_policy 2 usage --repo backend ff-only
reject_policy 2 usage --repo backend on-claim
reject_policy 2 repo_not_found --repo unknown both
reject_policy 3 repo_busy --repo local both

# Ignore the policy write after migration, leaving the v4 data copy alone.
sql "CREATE TRIGGER ignore_policy BEFORE UPDATE ON repositories
     WHEN (SELECT sql FROM sqlite_schema WHERE name='repositories') NOT LIKE '%previous_mode%'
     BEGIN SELECT RAISE(IGNORE); END"
reject_policy 1 policy_not_saved --repo backend on-book
sql 'DROP TRIGGER ignore_policy'
# A deferred failure at COMMIT must roll back the upgrade and the write.
sql "CREATE TABLE deferred_check(repo TEXT REFERENCES repositories(name) DEFERRABLE INITIALLY DEFERRED);
     CREATE TRIGGER reject_commit AFTER UPDATE ON repositories
     BEGIN INSERT INTO deferred_check VALUES('absent'); END"
reject_policy 1 sqlite_error --repo backend on-book
sql 'DROP TRIGGER reject_commit; DROP TABLE deferred_check'
preserved | cmp before -
echo 'PASS malformed requests, ignored writes and failed commits preserve schema 4'
policy on-book --dry-run | jq -e '.dry_run and (.changed|not) and .old_sync=="both" and .new_sync=="on-book"' >/dev/null
[[ $(mode) == ff-only && $(sql 'PRAGMA user_version') == 4 ]]
policy both | jq -e '(.changed|not) and .new_sync=="both"' >/dev/null
git -C "$b" remote set-url origin "$tmp/seed"
reject_policy 4 remote_changed --repo backend on-book
git -C "$b" remote set-url origin "$tmp/server.git"
git -C "$b" branch --unset-upstream main
reject_policy 4 upstream_invalid --repo backend on-book
git -C "$b" branch -q --set-upstream-to=origin/main main
[[ $(mode) == ff-only && $(sql 'PRAGMA user_version') == 4 ]]
policy on-book | jq -e '.changed and .old_sync=="both" and .new_sync=="on-book"' >/dev/null
policy on-book | jq -e '(.changed|not)' >/dev/null
[[ $(mode) == on-claim && $(sql 'PRAGMA user_version') == 5 && $(cat "$b/work") == preserve ]]
# An AFTER trigger can replace the result even when changes() is one.
sql "CREATE TRIGGER replace_policy AFTER UPDATE ON repositories WHEN NEW.sync_mode='both'
     BEGIN UPDATE repositories SET sync_mode='none' WHERE name=NEW.name; END"
expect_error 1 policy_not_saved pool set-sync --repo backend both
sql 'DROP TRIGGER replace_policy'
[[ $(mode) == on-claim ]]
preserved | cmp before -
echo 'PASS preview, upgrade, alias, failed validation and unrelated repository preservation'

"$cli" book task --repo backend >/dev/null
expect_error 3 repo_busy pool set-sync --repo backend none
mv server.git offline
"$cli" leave | jq -e '.status=="free"' >/dev/null
expect_error 4 claim_blocked book offline --repo backend
expect_error 3 repo_busy pool set-sync --repo backend both
expect_error 4 claim_blocked retry
mv offline server.git
"$cli" retry | jq -e '.state=="claimed" and .pulled_at!=null' >/dev/null
"$cli" leave >/dev/null
policy both | jq -e '.changed and .new_sync=="both"' >/dev/null
"$cli" book again --repo backend >/dev/null
mv server.git offline
expect_error 4 release_blocked leave
expect_error 3 repo_busy pool set-sync --repo backend on-book --dry-run
mv offline server.git
"$cli" retry | jq -e '.status=="free"' >/dev/null
"$cli" leave --session other >/dev/null
echo 'PASS held and blocked reservations, offline return, retry and restored two-way sync'

# Pause one Git call at a known point in the operation. Only the background
# command inherits PAUSE. A pool writer must still be able to make progress.
export REAL_GIT=$(command -v git) REAL_PATH=$(command -v realpath) BARRIER="$tmp"
mkdir shim
cat >shim/git <<'SH'
#!/usr/bin/env bash
if [[ -n ${PAUSE-} && ${3-} == "$PAUSE" && ! -e "$BARRIER/go" ]]; then
    sqlite3 -bail "$REPO_POOL/.repo-pool-bend/pool.db" 'BEGIN IMMEDIATE; ROLLBACK' || exit 1
    touch "$BARRIER/ready"
    for i in {1..600}; do
        [[ ! -e "$BARRIER/go" ]] || break
        sleep 0.05
    done
fi
exec "$REAL_GIT" "$@"
SH
# Start both launchers together so compilation does not consume Git's
# 15-second timeout. Hold the contender at pool discovery until Git pauses.
cat >shim/realpath <<'SH'
#!/usr/bin/env bash
if [[ ${CONTENDER-} == yes && ${1-} == -e && ${3-} == "$REPO_POOL" ]]; then
    for i in {1..600}; do
        [[ ! -e "$BARRIER/ready" ]] || break
        sleep 0.05
    done
    [[ -e "$BARRIER/ready" ]] || exit 1
fi
exec "$REAL_PATH" "$@"
SH
chmod +x shim/git shim/realpath
export PATH="$tmp/shim:$PATH"
pause_git() {
    rm -f ready go
    local pause=$1
    shift
    PAUSE="$pause" "$cli" "$@" >result 2>diagnostic &
    pid=$!
    export CONTENDER=yes
}
resume_git() {
    local rc=0
    unset CONTENDER
    [[ -f ready ]] || fail "Git never reached the barrier"
    touch go
    wait "$pid" || rc=$?
    [[ $rc == "${1:-0}" ]] || { cat diagnostic >&2; fail "unexpected exit $rc"; }
}

# The booking selected a candidate under none but has not locked it yet.
policy none >/dev/null
git -C seed commit -q --allow-empty -m advance
git -C seed push -q "$tmp/server.git" main
pause_git rev-parse book delayed --repo backend
policy on-book >/dev/null
resume_git
[[ $(git -C "$a" rev-parse HEAD) == $(git -C seed rev-parse HEAD) ]]
"$cli" leave >/dev/null
pause_git status book checking --repo backend
expect_error 3 busy pool set-sync --repo backend none
resume_git
"$cli" leave >/dev/null
mv server.git offline
expect_error 4 claim_blocked book retrying --repo backend
mv offline server.git
pause_git fetch retry
expect_error 3 repo_busy pool set-sync --repo backend none
resume_git
"$cli" leave >/dev/null
echo 'PASS delayed booking reloads policy, preflight and retry exclude changes'

git clone -q server.git extra
pause_git remote pool set-sync --repo backend both
"$cli" pool register extra --repo backend >/dev/null
resume_git 3
jq -e '.error.code=="repo_changed"' diagnostic >/dev/null
[[ $(mode) == on-claim ]]
sql "CREATE TRIGGER reject_policy BEFORE UPDATE OF sync_mode ON repositories BEGIN SELECT RAISE(ABORT,'stop'); END"
expect_error 1 sqlite_error pool set-sync --repo backend none
sql 'DROP TRIGGER reject_policy'
[[ $(mode) == on-claim ]]
"$cli" book usable --repo backend >/dev/null
"$cli" leave >/dev/null
echo 'PASS competing registration and failed write preserve a usable policy'

git -C "$b" switch -q main
mv "$b/work" saved
pause_git clone pool expand to 4 --repo backend
expect_error 3 busy pool set-sync --repo backend none
resume_git
pause_git clone pool create server.git 5 --repo backend
expect_error 3 busy pool set-sync --repo backend none
resume_git
[[ $(mode) == on-claim ]]
policy both | jq -e '.changed and .new_sync=="both"' >/dev/null
echo 'PASS setup and expansion serialize with policy changes'

# A published clone with an unfinished registration must be recovered first.
sql "CREATE TRIGGER stop_registration BEFORE INSERT ON checkouts BEGIN SELECT RAISE(ABORT,'stop'); END"
expect_error 1 sqlite_error pool expand to 6 --repo backend
sql 'DROP TRIGGER stop_registration'
expect_error 3 repo_busy pool set-sync --repo backend none
"$cli" pool expand to 6 --repo backend | jq -e '.healthy and .sync_mode=="both"' >/dev/null
echo 'PASS interrupted expansion retains the original policy through recovery'
