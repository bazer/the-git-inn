#!/usr/bin/env bash
set -euo pipefail
root=$(realpath "$(dirname "$0")/..")
source "$root/tests/fixture.sh"

"$cli" -h >help
python3 "$root/tests/completions.py" "$root"

unset GIT_INN_SESSION
"$cli" | cmp help -
"$cli" help | cmp help -
"$cli" --help | cmp help -
awk 'length > 80 {exit 1} END {if (NR>24) exit 1}' help
grep -q 'Your booking' help
"$cli" help commands >commands
grep -q 'pool create SOURCE' commands
grep -q -- '--repo NAME' commands
"$cli" help pool expand >page
"$cli" pool expand to 3 -h | cmp page -
"$cli" help book >page
"$cli" help book -h | cmp page -
"$cli" book 'Private test task' -h | cmp page -
grep -q 'maintenance remove ROOM REF TIP' commands
for topic in book room resume leave retry doctor history status pool 'pool create' 'pool register' 'pool expand' 'pool import' 'pool set-sync' maintenance 'maintenance remove' instructions; do
    read -ra words <<<"$topic"
    "$cli" help "${words[@]}" >page
    "$cli" "${words[@]}" -h | cmp page -
    grep -Fq "git inn $topic" page
done
expect_error 2 usage boook
grep -Fq 'Did you mean git inn book?' err
expect_error 2 usage book
grep -Fq 'book TASK' err
expect_error 2 usage book Test --session -h
expect_error 2 usage status --width 12
expect_error 2 usage pool expand to zero
expect_error 2 usage room list
# Validate interactive forms and terminal access before looking for a pool.
for selection in '' 'room topic' 'room refs/heads/topic' 'bad/name topic' 'room topic extra'; do
    read -ra items <<<"$selection"
    rc=0
    "$cli" maintenance remove "${items[@]}" </dev/null >out 2>err || rc=$?
    [[ $rc == 2 && ! -s out ]]
    jq -e '.error.code=="usage"' err >/dev/null
done
[[ ! -e $REPO_POOL ]]
repository seed
"$cli" pool create seed --repo demo --sync none >/dev/null
sql "ALTER TABLE repositories RENAME COLUMN sync_mode TO saved;
     ALTER TABLE repositories ADD COLUMN sync_mode TEXT NOT NULL DEFAULT 'none' CHECK(sync_mode IN ('none','ff-only'));
     UPDATE repositories SET sync_mode=saved;
     ALTER TABLE repositories DROP COLUMN saved;
     PRAGMA user_version=4;"
snapshot() { sql 'PRAGMA user_version'; sqlite3 "$db" .dump; }
snapshot >original

secret='--synthetic=private'
reject() {
    local rc=0
    "$cli" "$@" >out 2>err || rc=$?
    [[ $rc == 2 && ! -s out ]] && jq -e '.error.code == "usage"' err >/dev/null || fail "expected usage for $1"
    if grep -Fq synthetic err; then fail 'credential in diagnostic'; fi
    snapshot | cmp original - || fail "schema changed for $1"
}
reject book task --session
reject book task --session -h
reject --help --version
reject help book --version
grep -Fq "Use git inn --version [--details] on its own." err
reject book task --version
reject --version book task
reject room --path --version
reject room --path -h
reject room --repo demo
reject room list
reject room add demo
reject pool list
reject pool setup seed
reject pool import file
reject pool create seed 0
reject pool create seed --rooms 2
reject pool create seed --sync on-claim
reject pool set-sync ff-only
reject pool expand to
reject pool expand to 1001
reject init
reject setup seed --rooms 1
reject expand --rooms 2
reject import test
reject checkout list
reject repo list
reject claim auto
reject heartbeat repo-0
reject recover repo-0
reject status --json --show-tokens
reject book task --prefer repo-0
reject book task --task secret
reject book task --owner someone
reject book task --action release
reject book task --session --json
reject book task --session a --session b
reject book task --session=a
reject book task --session ""
reject book task --token=
reject --json book task --json
reject book task "--token=$secret" --token another
reject book task "--token=$secret"
reject book
reject book '  '
reject book task extra
CODEX_THREAD_ID='' reject book task
reject boook task
reject repo set-syn demo both
reject repo set-sync demo invalid
reject repo set-sync demo both --session private
reject status --json --table
reject release repo-0
reject repo add test --sync invalid
reject expand --rooms zero
# Reject an invalid explicit source before migration, even for a no-op.
reject pool expand to 2 --source 'seed?synthetic'
reject pool expand to 1 --source 'seed#synthetic'
reject instructions --repo 'invalid/name'

# Check precedence and option placement with a real booking on the old pool.
"$cli" --session explicit --pool "$REPO_POOL" book --repo demo task --json >lease
jq -e '.owner == "explicit" and .state == "claimed" and (has("token") | not)' lease >/dev/null
[[ $(sql 'PRAGMA user_version') == 5 ]]
"$cli" leave --session explicit >/dev/null
"$cli" --json pool --pool "$REPO_POOL" set-sync --repo demo --dry-run none >/dev/null
export GIT_INN_SESSION="fallback"
"$cli" book "thread" | jq -e '.owner=="thread"' >/dev/null
"$cli" leave >/dev/null
unset CODEX_THREAD_ID
# A project-local .env must not override the session supplied by the shell.
printf 'CODEX_THREAD_ID=from-file\n' >.env
"$cli" book "fallback" | jq -e '.owner=="fallback"' >/dev/null
rm .env
"$cli" room --path | grep -Fxq "$REPO_POOL/repo-0"
"$cli" status repo-0 --fast | jq -e 'length==1 and .[0].git.readiness=="unchecked"' >/dev/null
mkdir -p "$tmp/bin"
ln -s "$cli" "$tmp/bin/git-inn"
export PATH="$tmp/bin:$PATH"
source "$root/completions/inn-cd.bash"
inn-cd
[[ $PWD == "$REPO_POOL/repo-0" ]]
cd "$tmp"
"$cli" leave >/dev/null
if inn-cd 2>error; then fail 'entered a room after leave'; fi
[[ $PWD == "$tmp" ]]
echo 'PASS CLI validation, contextual help, precedence and migration'
