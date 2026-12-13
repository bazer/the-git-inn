#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

mkdir clones
repository clones/c1
repository clones/vMaster-2
"$cli" init >/dev/null
"$cli" repo add demo --sync none >/dev/null
"$cli" repo add empty --sync none >/dev/null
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
options=(--root clones --repo demo)
# Recreate the stage 3 schema. A preview must not lock out the old client.
sql 'BEGIN;
DROP TABLE imports;
ALTER TABLE settings DROP COLUMN time_zone;
ALTER TABLE events DROP COLUMN source_id;
ALTER TABLE events DROP COLUMN source_json;
PRAGMA user_version=2;
COMMIT;'
"$cli" import pool.json "${options[@]}" --dry-run | jq -e '.dry_run and .events==2' >/dev/null
[[ $(sql 'PRAGMA user_version') == 2 && $(sql "SELECT count(*) FROM sqlite_master WHERE name='imports'") == 0 ]]
"$cli" status | jq -e 'length==0' >/dev/null
[[ $(sql 'PRAGMA user_version') == 4 ]]
echo 'PASS dry run leaves schema v2 intact until the next regular open'

expect_error 2 cutover_required import pool.json "${options[@]}"
expect_error 2 cutover_required import pool.json "${options[@]}" --dry-run --legacy-stopped
for change in '.version=2' '.leases.c1.state="invalid"' '.leases.c1.token="--lost=secret"' \
    '.history[0].at="not a date"' 'del(.history[0].owner)' '.history[1].id=.history[0].id' '.leases.lost.operation="invalid"'; do
    jq "$change" pool.json >bad
    expect_error 2 invalid_import import bad "${options[@]}" --legacy-stopped
done
sed 's/"version":1/"version":1,"version":1/' original >bad
expect_error 2 invalid_import import bad "${options[@]}" --dry-run
for value in '"\u0000"' '"\u000b"' '("z" * 131072)'; do
    jq ".leases.c1.token=$value" original >bad
    expect_error 2 invalid_import import bad "${options[@]}" --dry-run
    expect_error 2 invalid_import import bad "${options[@]}" --legacy-stopped
done
ln -s .. clones/lost
expect_error 2 usage import pool.json "${options[@]}" --legacy-stopped
rm clones/lost
"$cli" import pool.json "${options[@]}" --dry-run | jq -e '.dry_run and .checkouts==4 and .leases==2 and .events==2' >/dev/null
[[ ! -e clones/c1/.git/repo-pool-bend.db && ! -e clones/vMaster-2/.git/repo-pool-bend.db ]]
[[ $(sql 'SELECT count(*) FROM checkouts') == 0 && $(sql 'SELECT count(*) FROM imports') == 0 ]]
echo 'PASS legacy validation, symlinks and dry run without registration'

sql "CREATE TRIGGER stop_import BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT,'fail'); END;"
expect_error 1 sqlite_error import pool.json "${options[@]}" --legacy-stopped
sql 'DROP TRIGGER stop_import'
[[ $(sql 'SELECT count(*) FROM checkouts') == 0 && $(sql 'SELECT count(*) FROM leases') == 0 ]]
"$cli" import pool.json "${options[@]}" --legacy-stopped | jq -e --arg digest "$(sha256sum pool.json | cut -d' ' -f1)" \
    '.sha256==$digest and (.dry_run|not) and (.already_imported|not) and .checkouts==4' >/dev/null
"$cli" status --repo demo >state
"$cli" history --details >events
(cd clones/c1 && unset REPO_POOL && "$cli" history --json --details) | cmp events -
! grep -q 'secret' state events || fail 'legacy token in public output'
jq -e '.[0].status=="unavailable" and .[1].lease.updated_at=="2020-03-04T08:13:34.125Z" and .[1].stale and .[2].status=="blocked" and .[3].status=="free"' state >/dev/null
jq -e --arg id "$(jq -er '.[1].lease.reservation_id' state)" '.[1].id=="legacy-1" and .[1].reservation_id==$id and .[0].id=="legacy-2"' events >/dev/null
[[ $(sql "SELECT source_json->>'$.custom.ok' FROM events WHERE source_id='prefix--old=secret==suffix'") == 1 ]]
[[ $(sql "SELECT metadata->>'$.custom' FROM imports") == 1 ]]
# Reopening an existing import uses the same public projection.
"$cli" import pool.json "${options[@]}" --legacy-stopped | jq -e '.already_imported' >/dev/null
"$cli" history --details | cmp events -
"$cli" history --table --details >table
! grep -q 'secret' table || fail 'private identifier in history table'
expect_error 2 usage heartbeat c1 --owner demo --token=
expect_error 2 usage heartbeat c1 --owner demo --token=--old=secret== --token x
"$cli" heartbeat c1 --owner demo --token=--old=secret== | jq -e '.state=="claimed"' >/dev/null
"$cli" release c1 --owner demo --token=--old=secret== >/dev/null
repository clones/lost
"$cli" checkout add demo clones/lost >/dev/null
"$cli" recover lost --owner demo --token=--lost=secret --action claim | jq -e '.state=="claimed"' >/dev/null
"$cli" release lost --owner demo --token=--lost=secret >/dev/null
"$cli" import pool.json "${options[@]}" --legacy-stopped | jq -e '.already_imported' >/dev/null
[[ $(sql 'SELECT count(*) FROM leases') == 0 ]]
expect_error 2 import_exists import pool.json --root clones --repo empty --dry-run
echo >>pool.json
expect_error 2 import_not_empty import pool.json "${options[@]}" --legacy-stopped
head -n -1 pool.json | cmp original -
[[ $(sql 'PRAGMA integrity_check') == ok && -z $(sql 'PRAGMA foreign_key_check') ]]
echo 'PASS atomic import, timestamps, redaction, recovery and idempotent retry'
