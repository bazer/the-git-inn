#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"
repository seed
git clone -q --bare seed server.git
"$cli" setup server.git --rooms 3 >/dev/null
token=$("$cli" claim repo-0 --task reserved | jq -er .token)
git -C "$REPO_POOL/repo-0" switch -qc task
touch "$REPO_POOL/repo-0/work"
expect_error 2 usage expand --rooms 0
expect_error 2 remote_mismatch expand --rooms 6 --source seed
(cd "$REPO_POOL" && unset REPO_POOL && "$cli" expand --rooms 6 --json) >result
jq -e '.total==6 and (.added|length)==3 and .healthy and .unavailable==[]' result >/dev/null
for n in 3 4 5; do
    room=repo-$n
    [[ -d $REPO_POOL/$room/.git && -f $REPO_POOL/$room/.git/repo-pool-bend.db ]]
    key=$("$cli" claim "$room" --task test | jq -er .token)
    "$cli" release "$room" --token "$key" >/dev/null
done
for n in 6 2; do
    "$cli" expand --rooms "$n" --json | jq -e '.total==6 and .added==[]' >/dev/null
done
echo keep >"$REPO_POOL/repo-7"
expect_error 4 path_conflict expand --rooms 8
jq -e '.error.details | .total==7 and (.path|endswith("/repo-7")) and (.added|length)==1' err >/dev/null
[[ $(cat "$REPO_POOL/repo-7") == keep ]]
rm "$REPO_POOL/repo-7"
"$cli" repo add other --sync none >/dev/null
expect_error 2 repo_required expand --rooms 7
expand=(expand --rooms 8 --repo server)
"$cli" "${expand[@]}" --json >one &
first=$!
"$cli" "${expand[@]}" --json >two &
second=$!
wait "$first"
wait "$second"
jq -es 'all(.[]; .total==8) and (map(.added|length)|add)==1' one two >/dev/null
[[ $(sql 'SELECT count(*) FROM checkouts') == 8 ]]
[[ -f $REPO_POOL/repo-0/work ]]
"$cli" heartbeat repo-0 --token "$token" | jq -e '.state=="claimed"' >/dev/null
rm "$REPO_POOL/repo-0/work"
"$cli" release repo-0 --token "$token" >/dev/null
echo 'PASS expand, occupied, no-op, collision, concurrent counts and discovery'

# A killed client cannot publish a partially written staging tree. Hold the
# clone long enough to make progress on an unrelated reservation.
mkdir shim
export REAL_GIT=$(command -v git)
cat >shim/git <<'SH'
#!/usr/bin/env bash
if [[ ${3-} == clone ]]; then
    echo "$$" >"$REPO_POOL/paused"
    while [[ ! -e $REPO_POOL/done ]]; do sleep .05; done
    exit 1
fi
exec "$REAL_GIT" "$@"
SH
chmod +x shim/git
PATH="$tmp/shim:$PATH" "$cli" expand --repo server --rooms 9 >paused.out 2>paused.err &
pid=$!
for i in {1..1000}; do
    [[ -s $REPO_POOL/paused ]] && break
    sleep .05
done
[[ -s $REPO_POOL/paused ]] || fail 'clone did not start'
token=$("$cli" claim repo-1 --task concurrent | jq -er .token)
kill -KILL "$pid"
wait "$pid" 2>/dev/null || true
touch "$REPO_POOL/done"
"$cli" expand --repo server --rooms 9 --json | jq -e '.total==9 and (.added|length)==1' >/dev/null
"$cli" release repo-1 --token "$token" >/dev/null
mv "$REPO_POOL/repo-8" missing
rc=0
"$cli" expand --repo server --rooms 9 --json >result || rc=$?
[[ $rc == 4 ]]
jq -e '.unavailable==["repo-8"] and .total==9 and .added==[] and (.healthy|not)' result >/dev/null
mv missing "$REPO_POOL/repo-8"
"$cli" expand --repo server --rooms 9 --table | grep -q '9 rooms'
echo 'PASS interrupted clone, independent writer, retry and unavailable rooms'

# A local-only setup has a clone binding even though it never fetches on
# reservation. Do not copy credentials or trust a changed remote.
export REPO_POOL="$tmp/local"
"$cli" setup server.git --rooms 1 --sync none >/dev/null
git -C "$REPO_POOL/repo-0" remote set-url origin https://user:synthetic-secret@example.invalid/private.git
expect_error 2 source_required expand --rooms 2
if grep -q synthetic-secret err; then fail 'credential leaked'; fi
expect_error 2 remote_mismatch expand --rooms 2 --source seed
"$cli" expand --rooms 2 --source server.git --json | jq -e '.total==2 and .sync_mode=="none"' >/dev/null
echo 'PASS explicit verified clone source and credential redaction'

# A missing checkout registered under an alias retains its path.
git clone -q server.git "$REPO_POOL/repo-2"
"$cli" checkout add server "$REPO_POOL/repo-2" --name alias >/dev/null
mv "$REPO_POOL/repo-2" saved
rc=0
"$cli" expand --rooms 4 --json >result || rc=$?
[[ $rc == 4 && ! -e $REPO_POOL/repo-2 && -d $REPO_POOL/repo-3 ]]
jq -e '.total==4 and .unavailable==["alias"]' result >/dev/null
echo 'PASS missing registered checkout retains its reserved path'

# Three registrations can reserve six distinct indexes across repositories.
export REPO_POOL="$tmp/aliases"
db="$REPO_POOL/.repo-pool-bend/pool.db"
"$cli" init >/dev/null
"$cli" repo add other --sync none >/dev/null
for i in 0 1 2; do
    path="$REPO_POOL/repo-$((i+3))"
    git clone -q server.git "$path"
    "$cli" checkout add other "$path" --name "repo-$i" >/dev/null
done
"$cli" setup server.git --rooms 1 | jq -e '.total==1 and (.added[0]|endswith("/repo-6"))' >/dev/null
echo 'PASS aliases reserve distinct name and path indexes'

token=$("$cli" claim repo-6 --task occupied | jq -er .token)
id=$(sql "SELECT reservation_id FROM leases WHERE checkout='repo-6'")
mv "$REPO_POOL/repo-6" occupied
rc=0
"$cli" expand --repo server --rooms 2 --source server.git --json >result || rc=$?
[[ $rc == 4 ]]
jq -e '.total==2 and .unavailable==["repo-6"] and (.healthy|not)' result >/dev/null
[[ $(sql "SELECT reservation_id FROM leases WHERE checkout='repo-6' AND state='claimed'") == "$id" ]]
mv occupied "$REPO_POOL/repo-6"
"$cli" release repo-6 --token "$token" >/dev/null
echo 'PASS missing occupied checkout remains reserved and counts as unavailable'

# Fail after mv, then reject a replacement clone, a copied marker and local work.
sql "CREATE TRIGGER stop_registration BEFORE INSERT ON checkouts BEGIN SELECT RAISE(ABORT,'stop'); END"
expect_error 1 sqlite_error expand --repo server --rooms 3
path="$REPO_POOL/repo-8"
jq -e --arg path "$path" '.error.details.path==$path and .error.details.total==2' err >/dev/null
[[ -d $path/.git && $(sql 'SELECT count(*) FROM pending_rooms') == 1 ]]
sql 'DROP TRIGGER stop_registration'
mv "$path" original
git clone -q server.git "$path"
expect_error 4 path_conflict expand --repo server --rooms 3
[[ ! -e $path/.git/repo-pool-bend.db ]]
cp original/.git/repo-pool-bend.db "$path/.git/"
expect_error 4 path_conflict expand --repo server --rooms 3
mv "$path" replacement
mv original "$path"
marker="$path/.git/repo-pool-bend.db"
sqlite3 "$marker" "UPDATE binding SET checkout='different'"
expect_error 4 path_conflict expand --repo server --rooms 3
[[ $(sqlite3 "$marker" 'SELECT checkout FROM binding') == different ]]
sqlite3 "$marker" "UPDATE binding SET checkout='repo-8'"
echo preserve >"$path/work"
expect_error 4 publication_changed expand --repo server --rooms 3
[[ $(cat "$path/work") == preserve ]]
rm "$path/work"
git -C "$path" remote set-url origin "$tmp/seed"
expect_error 4 publication_changed expand --repo server --rooms 3
git -C "$path" remote set-url origin "$tmp/server.git"
inode=$(stat -c %i "$path/.git/repo-pool-bend.db")
"$cli" expand --repo server --rooms 3 | jq -e '.healthy and .total==3 and (.added|length)==1' >/dev/null
[[ $(stat -c %i "$path/.git/repo-pool-bend.db") == "$inode" && $(sql 'SELECT count(*) FROM pending_rooms') == 0 ]]
token=$("$cli" claim repo-8 --task recovered | jq -er .token)
"$cli" release repo-8 --token "$token" >/dev/null
echo 'PASS publication recovery verifies original clone, binding, remote and work'
