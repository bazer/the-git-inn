#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"
repository seed
git clone -q --bare seed server.git
"$cli" pool create server.git 3 >/dev/null
"$cli" book reserved >/dev/null
git -C "$REPO_POOL/repo-0" switch -qc task
touch "$REPO_POOL/repo-0/work"
expect_error 2 usage pool expand to 0
expect_error 2 remote_mismatch pool expand to 6 --source seed
(cd "$REPO_POOL" && unset REPO_POOL && "$cli" pool expand to 6 --json) >result
jq -e '.total==6 and (.added|length)==3 and .healthy and .unavailable==[]' result >/dev/null
for n in 1 2 3 4 5; do
    room=repo-$n
    [[ -d $REPO_POOL/$room/.git && -f $REPO_POOL/$room/.git/repo-pool-bend.db ]]
    "$cli" book test --session "$room" | jq -e --arg room "$room" ' .checkout==$room' >/dev/null
done
for n in 1 2 3 4 5; do
    "$cli" leave --session "repo-$n" >/dev/null
done
for n in 6 2; do
    "$cli" pool expand to "$n" --json | jq -e '.total==6 and .added==[]' >/dev/null
done
echo keep >"$REPO_POOL/repo-7"
expect_error 4 path_conflict pool expand to 8
jq -e '.error.details | .total==7 and (.path|endswith("/repo-7")) and (.added|length)==1' err >/dev/null
[[ $(cat "$REPO_POOL/repo-7") == keep ]]
rm "$REPO_POOL/repo-7"
sql "INSERT INTO repositories(name,base_branch) VALUES('other','main')"
expect_error 2 repo_required pool expand to 7
expand=(pool expand to 8 --repo server)
"$cli" "${expand[@]}" --json >one &
first=$!
"$cli" "${expand[@]}" --json >two &
second=$!
wait "$first"
wait "$second"
jq -es 'all(.[]; .total==8) and (map(.added|length)|add)==1' one two >/dev/null
[[ $(sql 'SELECT count(*) FROM checkouts') == 8 ]]
[[ -f $REPO_POOL/repo-0/work ]]
"$cli" resume | jq -e '.state=="claimed"' >/dev/null
rm "$REPO_POOL/repo-0/work"
"$cli" leave >/dev/null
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
PATH="$tmp/shim:$PATH" "$cli" pool expand to 9 --repo server >paused.out 2>paused.err &
pid=$!
for i in {1..1000}; do
    [[ -s $REPO_POOL/paused ]] && break
    sleep .05
done
[[ -s $REPO_POOL/paused ]] || fail 'clone did not start'
"$cli" book concurrent --repo server >/dev/null
kill -KILL "$pid"
wait "$pid" 2>/dev/null || true
touch "$REPO_POOL/done"
"$cli" pool expand to 9 --repo server --json | jq -e '.total==9 and (.added|length)==1' >/dev/null
"$cli" leave >/dev/null
mv "$REPO_POOL/repo-8" missing
rc=0
"$cli" pool expand to 9 --repo server --json >result || rc=$?
[[ $rc == 4 ]]
jq -e '.unavailable==["repo-8"] and .total==9 and .added==[] and (.healthy|not)' result >/dev/null
mv missing "$REPO_POOL/repo-8"
"$cli" pool expand to 9 --repo server | jq -e '.total==9' >/dev/null
echo 'PASS interrupted clone, independent writer, retry and unavailable rooms'

# A local-only setup has a clone binding even though it never fetches on
# reservation. Do not copy credentials or trust a changed remote.
export REPO_POOL="$tmp/local"
"$cli" pool create server.git 1 --sync none >/dev/null
git -C "$REPO_POOL/repo-0" remote set-url origin https://user:synthetic-secret@example.invalid/private.git
expect_error 2 source_required pool expand to 2
if grep -q synthetic-secret err; then fail 'credential leaked'; fi
expect_error 2 remote_mismatch pool expand to 2 --source seed
"$cli" pool expand to 2 --source server.git --json | jq -e '.total==2 and .sync_mode=="none"' >/dev/null
echo 'PASS explicit verified clone source and credential redaction'

# A missing checkout registered under an alias retains its path.
git clone -q server.git "$REPO_POOL/repo-2"
"$cli" pool register --repo server "$REPO_POOL/repo-2" --name alias >/dev/null
mv "$REPO_POOL/repo-2" saved
rc=0
"$cli" pool expand to 4 --json >result || rc=$?
[[ $rc == 4 && ! -e $REPO_POOL/repo-2 && -d $REPO_POOL/repo-3 ]]
jq -e '.total==4 and .unavailable==["alias"]' result >/dev/null
echo 'PASS missing registered checkout retains its reserved path'

# Three registrations can reserve six distinct indexes across repositories.
export REPO_POOL="$tmp/aliases"
db="$REPO_POOL/.repo-pool-bend/pool.db"
mkdir "$REPO_POOL"
for i in 0 1 2; do
    path="$REPO_POOL/repo-$((i+3))"
    git clone -q server.git "$path"
    "$cli" --pool "$REPO_POOL" pool register --repo other --sync none "$path" --name "repo-$i" >/dev/null
done
"$cli" pool create server.git 1 | jq -e '.total==1 and (.added[0]|endswith("/repo-6"))' >/dev/null
echo 'PASS aliases reserve distinct name and path indexes'

"$cli" book occupied --repo server >/dev/null
id=$(sql "SELECT reservation_id FROM leases WHERE checkout='repo-6'")
mv "$REPO_POOL/repo-6" occupied
rc=0
"$cli" pool expand to 2 --repo server --source server.git --json >result || rc=$?
[[ $rc == 4 ]]
jq -e '.total==2 and .unavailable==["repo-6"] and (.healthy|not)' result >/dev/null
[[ $(sql "SELECT reservation_id FROM leases WHERE checkout='repo-6' AND state='claimed'") == "$id" ]]
mv occupied "$REPO_POOL/repo-6"
"$cli" leave >/dev/null
echo 'PASS missing occupied checkout remains reserved and counts as unavailable'

# Fail after mv, then reject a replacement clone, a copied marker and local work.
sql "CREATE TRIGGER stop_registration BEFORE INSERT ON checkouts BEGIN SELECT RAISE(ABORT,'stop'); END"
expect_error 1 sqlite_error pool expand to 3 --repo server
path="$REPO_POOL/repo-8"
jq -e --arg path "$path" '.error.details.path==$path and .error.details.total==2' err >/dev/null
[[ -d $path/.git && $(sql 'SELECT count(*) FROM pending_rooms') == 1 ]]
sql 'DROP TRIGGER stop_registration'
mv "$path" original
git clone -q server.git "$path"
expect_error 4 path_conflict pool expand to 3 --repo server
[[ ! -e $path/.git/repo-pool-bend.db ]]
cp original/.git/repo-pool-bend.db "$path/.git/"
expect_error 4 path_conflict pool expand to 3 --repo server
mv "$path" replacement
mv original "$path"
marker="$path/.git/repo-pool-bend.db"
sqlite3 "$marker" "UPDATE binding SET checkout='different'"
expect_error 4 path_conflict pool expand to 3 --repo server
[[ $(sqlite3 "$marker" 'SELECT checkout FROM binding') == different ]]
sqlite3 "$marker" "UPDATE binding SET checkout='repo-8'"
echo preserve >"$path/work"
expect_error 4 publication_changed pool expand to 3 --repo server
[[ $(cat "$path/work") == preserve ]]
rm "$path/work"
git -C "$path" remote set-url origin "$tmp/seed"
expect_error 4 publication_changed pool expand to 3 --repo server
git -C "$path" remote set-url origin "$tmp/server.git"
inode=$(stat -c %i "$path/.git/repo-pool-bend.db")
"$cli" pool expand to 3 --repo server | jq -e '.healthy and .total==3 and (.added|length)==1' >/dev/null
[[ $(stat -c %i "$path/.git/repo-pool-bend.db") == "$inode" && $(sql 'SELECT count(*) FROM pending_rooms') == 0 ]]
"$cli" book recovered --repo server >/dev/null
"$cli" leave >/dev/null
echo 'PASS publication recovery verifies original clone, binding, remote and work'
