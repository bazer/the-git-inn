#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

path_error() {
    local expected=$1 code=$2 rc=0
    shift 2
    "$cli" "$@" --path >out 2>err || rc=$?
    [[ $rc == "$expected" && ! -s out ]] || fail "expected --path exit $expected, got $rc"
    jq -e --arg code "$code" '.error.code == $code' err >/dev/null || fail "expected $code"
    if grep -Eq 'SECRET|github.com|unrelated' err; then fail 'private data in path error'; fi
}

room_error() {
    path_error "$@"
    expect_error "$@"
}

"$cli" -h | grep -F 'room [--session NAME] [--repo REPO] [--path|--json]' >/dev/null
path_error 2 usage room --json
expect_error 2 usage --path room
path_error 2 usage room --path
path_error 2 usage room --table
path_error 2 usage room --help
path_error 2 usage room --version
path_error 2 usage status
path_error 2 usage

repository seed
"$cli" init >/dev/null
"$cli" repo add backend --remote upstream --sync none >/dev/null
second="café 雪 checkout "
git clone -qo upstream seed c1
git clone -qo upstream seed "$second"
"$cli" checkout add backend c1 >/dev/null
"$cli" checkout add backend "$second" --name c2 >/dev/null
sql 'ALTER TABLE settings DROP COLUMN time_zone; PRAGMA user_version=3'
room_error 3 no_session room
[[ $(sql 'PRAGMA user_version') == 3 ]]
[[ $(sql "SELECT count(*) FROM sqlite_master WHERE name='sessions'") == 0 ]]
[[ $(sql "SELECT count(*) FROM pragma_table_info('settings') WHERE name='time_zone'") == 0 ]]
CODEX_THREAD_ID= room_error 2 usage room
room_error 2 usage room --show-tokens
"$cli" book first >/dev/null
"$cli" book second --session other >/dev/null
git -C c1 switch -qc feature/one
git -C "$second" switch -q --detach
# Both clones still share the same upstream. A flag overrides the environment.
checkout_snapshot() {
    local dir
    for dir in c1 "$second"; do
        git -C "$dir" show-ref --head
        sha256sum "$dir"/.git/{HEAD,index,repo-pool-bend.db}
    done
}
checkout_snapshot >checkouts
before=$(sql .dump | sha256sum)
(cd pool && unset REPO_POOL && GIT_TRACE="$tmp/trace" "$cli" room --path) >result
printf '%s\n' "$tmp/c1" | cmp - result
(cd c1 && unset REPO_POOL && GIT_TRACE="$tmp/trace" "$cli" --path room --session other --repo backend) >result
printf '%s\n' "$tmp/$second" | cmp - result
[[ $(sql .dump | sha256sum) == "$before" ]]
checkout_snapshot | cmp - checkouts
git -C "$second" remote remove upstream
before=$(sql .dump | sha256sum)
(cd pool && unset REPO_POOL && GIT_TRACE="$tmp/trace" "$cli" room --json) >result
"$cli" room | cmp - result
grep -q 'remote get-url' trace
if grep -q 'git fetch' trace; then fail 'room fetched'; fi
jq -e --arg dir "$tmp/c1" '.=={checkout:"c1",path:$dir,repository:"backend",
    branch:"feature/one",base:"main",state:"claimed"}' result >/dev/null
(cd c1 && unset REPO_POOL && "$cli" room --session other --repo backend --json) >result
jq -e --arg dir "$tmp/$second" '.checkout=="c2" and .path==$dir and .repository=="backend" and .branch==null' result >/dev/null
room_error 3 no_session room --session missing
room_error 3 session_conflict room --repo wrong
[[ $(sql .dump | sha256sum) == "$before" ]]
echo 'PASS read-only room discovery and selection across two active bookings'

check_remote() {
    git -C c1 remote set-url upstream "$1"
    "$cli" room --json >result 2>diagnostics
    [[ ! -s diagnostics ]]
    jq -e --arg repo "$2" '.repository==$repo' result >/dev/null
    if grep -Fq SECRET result || grep -Fq "$(sql "SELECT token FROM leases WHERE checkout='c1'")" result; then
        fail "credential in room output"
    fi
}
check_remote https://github.com/Org-1/My.repo.git Org-1/My.repo
check_remote git@github.com:org/test_repo.git org/test_repo
check_remote ssh://git@github.com/org/test/ org/test
for url in https://example.com/org/repo https://SECRET@github.com/org/repo \
    https://github.com.evil/org/repo "https://github.com/org/repo?SECRET" \
    https://github.com/org/repo#SECRET https://github.com/org/repo/SECRET \
    https://github.com/org/.. git@github.com:/org/repo https://github.com//repo \
    "https://github.com/org/$(printf '%060000d' 0)"; do
    check_remote "$url" backend
done
echo 'PASS GitHub names and private, malformed or oversized remote fallback'

sql "UPDATE leases SET updated_at=1 WHERE checkout='c1'"
room_error 3 session_stale room
sql "UPDATE leases SET state='blocked',operation='release' WHERE checkout='c1'"
room_error 4 session_pending room
sql "UPDATE leases SET state='claiming',operation='claim' WHERE checkout='c1'"
room_error 4 session_pending room
export CODEX_THREAD_ID=other
ln -s "$second" alias
sql "UPDATE checkouts SET path='$tmp/alias' WHERE name='c2'"
room_error 4 binding_invalid room
sql "UPDATE checkouts SET path='$tmp/$second' WHERE name='c2'"
marker="$second"/.git/repo-pool-bend.db
cp "$marker" saved
sqlite3 "$marker" "UPDATE location SET root='wrong'"
room_error 4 binding_invalid room
cp saved "$marker"
sqlite3 "$marker" "UPDATE binding SET checkout='c1'"
room_error 4 binding_invalid room
cp saved "$marker"
sql "ALTER TABLE sessions RENAME TO original;
     CREATE TABLE sessions AS SELECT * FROM original;
     INSERT INTO sessions SELECT * FROM original WHERE session='other'"
room_error 3 session_ambiguous room
sql "DELETE FROM sessions; INSERT INTO sessions SELECT * FROM original;
     UPDATE sessions SET token='SECRET' WHERE session='other'"
room_error 3 session_changed room
! grep -Fq SECRET err || fail 'credential in room error'
echo 'PASS stale, pending, inconsistent and ambiguous rooms rejected'

# Simulate a return between reading the binding and reporting the path.
sql 'DROP TABLE sessions; ALTER TABLE original RENAME TO sessions'
sql "CREATE TABLE saved_session AS SELECT * FROM sessions WHERE session='other'"
mkdir shim
export REAL_GIT=$(command -v git) ROOM_DB="$db"
cat >shim/git <<'SH'
#!/usr/bin/env bash
set -eu
if [[ " $* " == *" remote get-url "* ]]; then
    sqlite3 "$ROOM_DB" "DELETE FROM sessions WHERE session='other'"
fi
exec "$REAL_GIT" "$@"
SH
chmod +x shim/git
PATH="$tmp/shim:$PATH" expect_error 3 session_changed room
sql "INSERT INTO sessions SELECT * FROM saved_session; DROP TABLE saved_session"
PATH="$tmp/shim:$PATH" path_error 3 session_changed room
echo 'PASS a binding lost during Git inspection suppresses the result'

# A synchronized repository binds to the effective fetch URL at registration.
git clone -qo upstream seed bound
"$cli" repo add tracked --remote upstream >/dev/null
"$cli" checkout add tracked bound >/dev/null
export CODEX_THREAD_ID=tracked-session
"$cli" book third --repo tracked >/dev/null
before=$(sql .dump | sha256sum)
GIT_TRACE="$tmp/bound-trace" "$cli" room --json | jq -e '.checkout=="bound" and .repository=="tracked"' >/dev/null
[[ $(grep -c 'remote get-url' bound-trace) == 1 ]]
git -C bound remote set-url upstream https://github.com/unrelated/project.git
GIT_TRACE="$tmp/bound-trace" room_error 4 remote_changed room
git -C bound remote set-url upstream https://SECRET@github.com/unrelated/project.git
GIT_TRACE="$tmp/bound-trace" room_error 4 remote_changed room
if grep -Eq 'SECRET|github.com|unrelated' err; then fail 'remote leaked in error'; fi
git -C bound remote set-url upstream "https://github.com/org/$(printf '%060000d' 0)"
GIT_TRACE="$tmp/bound-trace" room_error 4 remote_changed room
git -C bound remote remove upstream
GIT_TRACE="$tmp/bound-trace" room_error 4 remote_changed room
if grep -q 'git fetch' bound-trace; then fail 'bound lookup fetched'; fi
[[ $(sql .dump | sha256sum) == "$before" ]]
echo 'PASS one observed URL, changed or absent bound remote rejected without fetch or heartbeat'

# Model an already booked GitHub repository without contacting GitHub.
url=https://github.com/Org/Bound.git
identity=$(printf %s "$url" | sha256sum)
sql "UPDATE repositories SET remote_identity='${identity%% *}' WHERE name='tracked'"
git -C bound remote add upstream "$url"
before=$(sql .dump | sha256sum)
GIT_TRACE="$tmp/slug-trace" "$cli" room --json | jq -e '.repository=="Org/Bound"' >/dev/null
[[ $(grep -c 'remote get-url' slug-trace) == 1 ]]
if grep -q 'git fetch' slug-trace; then fail 'GitHub lookup fetched'; fi
[[ $(sql .dump | sha256sum) == "$before" ]]
echo 'PASS matching bound GitHub address projects its owner and repository'

# Model registered paths containing controls without exposing them in diagnostics.
for control in $'\n' $'\r' $'\033' $'\u0085' $'\u061c' $'\u200e' $'\u200f' $'\u2028' $'\u2029' $'\u202e'; do
    unsafe="SECRETroom${control}"
    mv bound "$unsafe"
    sql "UPDATE checkouts SET path='$tmp/$unsafe' WHERE name='bound'"
    path_error 4 unsafe_path room
    grep -Fq -- '--json' err
    "$cli" room --json | jq -e --arg path "$tmp/$unsafe" '.path==$path' >/dev/null
    mv "$unsafe" bound
done
sql "UPDATE checkouts SET path='$tmp/bound' WHERE name='bound'"
echo 'PASS controls rejected with a JSON fallback for the exact path'

mv bound original-clone
room_error 4 binding_invalid room
git clone -qo upstream seed bound
room_error 4 binding_invalid room
[[ ! -e bound/.git/repo-pool-bend.db ]]
"$cli" --pool foreign init >/dev/null
"$cli" --pool foreign repo add tracked --remote upstream >/dev/null
"$cli" --pool foreign checkout add tracked bound >/dev/null
room_error 4 binding_invalid room
[[ $(sql .dump | sha256sum) == "$before" ]]
echo 'PASS missing checkout and replacement with absent or foreign marker rejected'
