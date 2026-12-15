#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

pool=$REPO_POOL
unset REPO_POOL
mkdir -p "$pool/sub/inner" elsewhere
repository 'clone π'
"$cli" --pool "$pool" pool register 'clone π' --repo backend --sync none --name c1 >/dev/null
ln -s "$pool/sub/inner" elsewhere/link
(cd elsewhere/link && "$cli" status --fast) | jq -e '.[0].repository=="backend"' >/dev/null

# Explicit registration can create a nested pool beneath an existing pool.
repository nested-room
"$cli" --pool "$pool/sub" pool register nested-room --repo nested --sync none >/dev/null
(
    cd "$pool/sub/inner"
    "$cli" status --fast | jq -e '.[0].repository=="nested"' >/dev/null
    export REPO_POOL="$pool"
    "$cli" status --fast | jq -e '.[0].repository=="backend"' >/dev/null
    "$cli" --pool .. status --fast | jq -e '.[0].repository=="nested"' >/dev/null
    expect_error 2 pool_not_found --pool . status
    export REPO_POOL=.
    expect_error 2 pool_not_found status
)
(cd elsewhere && expect_error 2 pool_not_found status)
[[ ! -e elsewhere/.repo-pool-bend ]]
echo 'PASS explicit, environment and nearest physical pool precedence, including nested registration'

mkdir -p 'clone π/dir/sub'
ln -s 'clone π/dir/sub' shortcut
(cd shortcut && "$cli" doctor --json) | jq -e --arg dir "$pool" --arg db "$db" \
    '.root==$dir and .database==$db and .time_zone=="UTC"' >/dev/null
(cd shortcut && "$cli" book discover) | jq -e '.checkout=="c1"' >/dev/null
(cd 'clone π/dir' && "$cli" resume) | jq -e '.state=="claimed"' >/dev/null
(cd 'clone π' && REPO_POOL="$pool/sub" "$cli" status --fast) | jq -e '.[0].repository=="nested"' >/dev/null
repository "$pool/sub/c2"
"$cli" --pool "$pool" pool register "$pool/sub/c2" --repo backend >/dev/null
(cd "$pool/sub/c2" && "$cli" status --fast) | jq -e '.[0].repository=="nested"' >/dev/null
echo 'PASS checkout marker discovery, symlinks, Unicode paths and parent priority'

# Copied, redirected or mismatched markers must not select or upgrade a pool.
marker=.git/repo-pool-bend.db
cp -a 'clone π' copy
sql 'BEGIN; ALTER TABLE settings DROP COLUMN time_zone; PRAGMA user_version=3; COMMIT;'
(cd copy && expect_error 2 binding_invalid status)
[[ $(sql 'PRAGMA user_version') == 3 ]]
rm "copy/$marker"
ln -s "$tmp/clone π/$marker" "copy/$marker"
(cd copy && expect_error 2 binding_invalid status)
sqlite3 "clone π/$marker" "UPDATE binding SET pool_id='wrong'"
(cd 'clone π' && expect_error 2 binding_invalid status && rm out err)
[[ $(sql 'PRAGMA user_version') == 3 ]]
sqlite3 "clone π/$marker" "UPDATE binding SET pool_id='$(sql 'SELECT id FROM settings')'; DROP TABLE location;"
(cd 'clone π' && expect_error 2 pool_location_missing status && rm out err)
"$cli" --pool "$pool" status --json | jq -e '.[0].status=="claimed"' >/dev/null
[[ $(sql 'PRAGMA user_version') == 5 && $(sql 'SELECT time_zone FROM settings') == UTC ]]
inode=$(stat -c %i "clone π/$marker")
"$cli" --pool "$pool" pool register 'clone π' --repo backend --name c1 >/dev/null
[[ $(stat -c %i "clone π/$marker") == "$inode" ]]
(cd shortcut && "$cli" leave) | jq -e '.status=="free"' >/dev/null
[[ $(sql 'SELECT count(*) FROM leases') == 0 ]]
echo 'PASS marker verification before migration and in-place v3 upgrade with a live lease'

export REPO_POOL="$tmp/recovery"
mkdir rooms
cat >missing.json <<'JSON'
{"version":1,"leases":{},"history":[{"id":"e","repo":"lost","event":"released","reservation_id":"old",
"owner":"demo","task":"Archive","at":"2020-03-04T08:12:35Z"}]}
JSON
"$cli" --pool "$REPO_POOL" pool import missing.json --root rooms --repo demo --sync none --legacy-stopped >/dev/null
repository rooms/lost
repository rooms/ready
register_room rooms/ready
expect_error 2 checkout_exists pool register rooms/lost --name wrong
inode=$(stat -c %i "rooms/lost/$marker")
"$cli" status | jq -e '.[0].status=="unavailable" and .[0].note=="binding_incomplete" and .[1].status=="free"' >/dev/null
rc=0
"$cli" doctor >report || rc=$?
[[ $rc == 4 ]]
jq -e '.issues==["lost unavailable binding_incomplete"]' report >/dev/null
"$cli" book sibling | jq -e '.checkout=="ready"' >/dev/null
register_room rooms/lost
[[ $(stat -c %i "rooms/lost/$marker") == "$inode" ]]
"$cli" doctor | jq -e '.healthy' >/dev/null
expect_error 3 checkout_registered --pool "$pool" pool register rooms/lost --repo backend
"$cli" doctor | jq -e '.healthy' >/dev/null
echo 'PASS isolated incomplete marker and in-place registration retry'

python3 - "$cli" "rooms/lost/$marker" <<'PYTHON'
import json
import sqlite3
import subprocess
import sys

cli, marker = sys.argv[1:]
with sqlite3.connect(marker) as lock:
    lock.execute("BEGIN EXCLUSIVE")
    status = json.loads(subprocess.check_output([cli, "status", "--json"]))
    assert status[0]["note"] == "busy" and status[1]["status"] == "claimed"
    result = subprocess.run([cli, "book", "busy", "--session", "other"], capture_output=True)
    assert result.returncode == 3 and json.loads(result.stderr)["error"]["code"] == "no_checkout"
    lock.rollback()
PYTHON
"$cli" doctor | jq -e '.healthy' >/dev/null
echo 'PASS an exclusive marker lock is temporary and local to its checkout'
