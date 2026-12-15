#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

terminal() {
    local command
    printf -v command '%q ' "$cli" "$@"
    SHELL="$BASH" script -qec "$command" /dev/null </dev/null | tr -d '\r'
}

mkdir clones
repository clones/c1
repository clones/vMaster-2
cat >pool.json <<'JSON'
{
  "version":1,"custom":true,
  "leases":{
    "c1":{"state":"claimed","token":"--old=secret==","owner":"demo","task":"Restore café menu",
          "claimed_at":"2020-03-04T10:12:34+02:00","updated_at":"2020-03-04T10:13:34.125+02:00"},
    "lost":{"state":"blocked","operation":"claim","token":"--lost=secret","owner":"demo","task":"Recovery",
            "claimed_at":"2020-03-04T10:12:34Z","updated_at":"2020-03-04T10:15:34Z"}
  },
  "history":[
    {"id":"prefix--old=secret==suffix","repo":"c1","event":"claimed","reservation_id":"--old=secret==","owner":"demo","task":"Restore café menu","at":"2020-03-04T08:12:34Z","custom":{"ok":true}},
    {"id":"--old=secret==","repo":"archive","event":"released","reservation_id":"archive-secret","owner":"demo","task":"Older","at":"2020-03-04T08:12:35Z"}
  ]
}
JSON
cp pool.json original
options=(--root clones --repo demo --sync none)
new=(--pool "$REPO_POOL" pool import)
expect_error 2 usage pool import pool.json "${options[@]}" --legacy-stopped
expect_error 2 usage "${new[@]}" pool.json "${options[@]}" --dry-run
expect_error 2 legacy_reservations "${new[@]}" pool.json "${options[@]}" --legacy-stopped
"$cli" "${new[@]}" pool.json "${options[@]}" >preview
jq -e '.dry_run and .checkouts==4 and .leases==2 and .events==2 and
    .rooms==["archive","c1","lost","vMaster-2"] and .missing==["archive","lost"] and
    .reservations==[{"room":"c1","state":"claimed"},{"room":"lost","state":"blocked"}]' preview >/dev/null
! grep -q secret preview || fail 'private identifier in preview'
terminal "${new[@]}" pool.json "${options[@]}" --json | cmp preview -
jq '.leases.c1.task="private\u001b[31m" | .history[0].owner="hidden"' original >unsafe.json
terminal "${new[@]}" unsafe.json "${options[@]}" >report
grep -Fxq 'Import preview. No changes.' report
grep -Fxq 'Rooms: archive, c1, lost, vMaster-2' report
grep -Fxq 'Missing clones: archive, lost' report
grep -Fxq 'Active reservations: c1 (claimed), lost (blocked)' report
grep -Fxq 'History events: 2' report
grep -Fq 'Finish all reservations' report
! grep -Eq $'secret|private|hidden|\033|[{}]' report || fail 'private data or control in terminal preview'
ln -s clones linked
for root in linked linked/ linked///; do
    expect_error 2 usage "${new[@]}" pool.json --root "$root" --repo demo --sync none
done
[[ ! -e $REPO_POOL && ! -e clones/c1/.git/repo-pool-bend.db ]]
mkdir vacant
echo '{"version":1,"leases":{}}' >empty.json
"$cli" "${new[@]}" empty.json --root vacant --repo empty --legacy-stopped >/dev/null
[[ $(sql 'SELECT base_branch,remote,sync_mode FROM repositories') == 'main|origin|on-claim' ]]
expect_error 2 repo_exists pool import empty.json --root vacant --repo empty --sync none
echo 'PASS preview and rejected cutover leave a new destination untouched'

# Recreate the stage 3 schema. A preview must not lock out the old client.
sql 'BEGIN;
DROP TABLE imports;
ALTER TABLE settings DROP COLUMN time_zone;
ALTER TABLE events DROP COLUMN source_id;
ALTER TABLE events DROP COLUMN source_json;
PRAGMA user_version=2;
COMMIT;'
"$cli" pool import pool.json "${options[@]}" | jq -e '.dry_run and .events==2' >/dev/null
[[ $(sql 'PRAGMA user_version') == 2 && $(sql "SELECT count(*) FROM sqlite_master WHERE name='imports'") == 0 ]]
expect_error 2 legacy_reservations pool import pool.json "${options[@]}" --legacy-stopped
[[ $(sql 'PRAGMA user_version') == 2 ]]
"$cli" status | jq -e 'length==0' >/dev/null
[[ $(sql 'PRAGMA user_version') == 5 ]]
echo 'PASS dry run leaves schema v2 intact until the next regular open'

for change in '.version=2' '.leases.c1.state="invalid"' '.leases.c1.token="--lost=secret"' \
    '.history[0].at="not a date"' 'del(.history[0].owner)' '.history[1].id=.history[0].id' '.leases.lost.operation="invalid"'; do
    jq "$change" pool.json >bad
    expect_error 2 invalid_import pool import bad "${options[@]}" --legacy-stopped
done
sed 's/"version":1/"version":1,"version":1/' original >bad
expect_error 2 invalid_import pool import bad "${options[@]}"
for value in '"\u0000"' '"\u000b"' '("z" * 131072)'; do
    jq ".leases.c1.token=$value" original >bad
    expect_error 2 invalid_import pool import bad "${options[@]}"
    expect_error 2 invalid_import pool import bad "${options[@]}" --legacy-stopped
done
ln -s .. clones/lost
expect_error 2 usage pool import pool.json "${options[@]}"
rm clones/lost
ln -s .. clones/vMaster-link
expect_error 2 usage pool import pool.json "${options[@]}"
rm clones/vMaster-link
"$cli" pool import pool.json "${options[@]}" | jq -e '.dry_run and .checkouts==4 and .leases==2 and .events==2' >/dev/null
[[ ! -e clones/c1/.git/repo-pool-bend.db && ! -e clones/vMaster-2/.git/repo-pool-bend.db ]]
[[ $(sql 'SELECT count(*) FROM checkouts') == 0 && $(sql 'SELECT count(*) FROM imports') == 0 ]]
echo 'PASS legacy validation, symlinks and dry run without registration'

cmp original pool.json
jq '.leases={} | .history += [{id:"last",repo:"c1",event:"released",reservation_id:"--old=secret==",owner:"demo",task:"Restore café menu",at:"2020-03-04T10:13:34.125+02:00"}]' original >pool.json
cp pool.json settled
sql "CREATE TRIGGER stop_import BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT,'fail'); END;"
expect_error 1 sqlite_error pool import pool.json "${options[@]}" --legacy-stopped
sql 'DROP TRIGGER stop_import'
[[ $(sql 'SELECT count(*) FROM checkouts') == 0 && $(sql 'SELECT count(*) FROM leases') == 0 ]]
# Fail on the second marker after the first has committed. The pool must
# roll back, and retry must accept its own marker and finish the other.
marker=clones/vMaster-2/.git/repo-pool-bend.db
sqlite3 "$marker" "CREATE TABLE location(singleton INTEGER PRIMARY KEY,root TEXT);
CREATE TRIGGER stop_marker BEFORE INSERT ON location BEGIN SELECT RAISE(ABORT,'fail'); END;"
expect_error 1 sqlite_error pool import pool.json "${options[@]}" --legacy-stopped
[[ -s clones/c1/.git/repo-pool-bend.db && $(sql 'SELECT count(*) FROM imports') == 0 ]]
[[ $(sql "SELECT count(*) FROM repositories WHERE name='demo'") == 0 ]]
sqlite3 "$marker" 'DROP TRIGGER stop_marker'
"$cli" pool import pool.json "${options[@]}" --legacy-stopped | jq -e --arg digest "$(sha256sum pool.json | cut -d' ' -f1)" \
    '.sha256==$digest and (.dry_run|not) and (.already_imported|not) and .checkouts==3' >/dev/null
"$cli" status --repo demo >state
"$cli" history --details >events
(cd clones/c1 && unset REPO_POOL && "$cli" history --json --details) | cmp events -
! grep -q 'secret' state events || fail 'legacy token in public output'
jq -e '.[0].status=="unavailable" and .[1].status=="free" and .[2].status=="free"' state >/dev/null
jq -e '.[2].id=="legacy-1" and .[2].reservation_id==.[0].reservation_id and .[1].id=="legacy-2"
    and .[0].at=="2020-03-04T08:13:34.125Z" and .[0].owner=="demo" and .[0].task=="Restore café menu"' events >/dev/null
[[ $(sql "SELECT source_json->>'$.custom.ok' FROM events WHERE source_id='prefix--old=secret==suffix'") == 1 ]]
[[ $(sql "SELECT metadata->>'$.custom' FROM imports") == 1 ]]
# Reopening an existing import uses the same public projection.
"$cli" pool import pool.json "${options[@]}" --legacy-stopped | jq -e '.already_imported' >/dev/null
"$cli" history --details | cmp events -
"$cli" history --table --details >table
! grep -q 'secret' table || fail 'private identifier in history table'
cmp settled pool.json
[[ $(sql 'SELECT count(*) FROM events') == 3 ]]
[[ $(sql 'SELECT count(*) FROM leases') == 0 ]]
expect_error 2 import_exists pool import pool.json --root clones --repo empty
echo >>pool.json
expect_error 2 import_not_empty pool import pool.json "${options[@]}" --legacy-stopped
head -n -1 pool.json | cmp settled -
[[ $(sql 'PRAGMA integrity_check') == ok && -z $(sql 'PRAGMA foreign_key_check') ]]
echo 'PASS atomic import, timestamps, redaction, recovery and idempotent retry'

# A fresh cutover validates local remotes before creating the destination.
mkdir network
repository network/vMaster-api
git -C network/vMaster-api remote add upstream "$tmp/remote.git"
git clone -q --bare network/vMaster-api remote.git
git -C network/vMaster-api branch trunk
before=$(git -C network/vMaster-api rev-parse HEAD)
custom=(--pool "$tmp/custom" pool import empty.json --root network --repo api)
expect_error 2 remote_missing "${custom[@]}" --legacy-stopped
[[ ! -e custom && ! -e network/vMaster-api/.git/repo-pool-bend.db ]]
settings=(--base-branch trunk --remote upstream --sync both)
terminal "${custom[@]}" "${settings[@]}" >report
grep -Fq 'Repeat with --legacy-stopped' report
terminal "${custom[@]}" "${settings[@]}" --legacy-stopped >report
grep -Fxq 'Import complete.' report
grep -Fxq 'Rooms: vMaster-api' report
grep -Fxq 'Missing clones: none' report
grep -Fxq 'Active reservations: none' report
grep -Fq 'doctor, status and history' report
terminal "${custom[@]}" --legacy-stopped >report
grep -Fxq 'Already imported. No changes.' report
grep -Fxq 'History events: 0' report
"$cli" "${custom[@]}" --legacy-stopped | jq -e '.already_imported' >/dev/null
[[ $(sqlite3 custom/.repo-pool-bend/pool.db 'SELECT base_branch,remote,sync_mode FROM repositories') == 'trunk|upstream|both' ]]
[[ $(git -C network/vMaster-api branch --show-current) == main && $(git -C network/vMaster-api rev-parse HEAD) == "$before" ]]
echo 'PASS fresh cutover checks remotes, preserves settings and leaves Git branches alone'
