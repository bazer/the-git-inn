#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

# Include CHECK and UNIQUE clauses from the DDL as well as column order,
# nullability, defaults, foreign keys, index keys and their sort directions.
snapshot() {
    sql "SELECT type,name,replace(replace(sql,' ',''),char(10),'') FROM sqlite_schema ORDER BY type,name;
         SELECT m.name,p.* FROM sqlite_schema m,pragma_table_xinfo(m.name) p WHERE m.type='table' ORDER BY m.name,p.cid;
         SELECT m.name,f.* FROM sqlite_schema m,pragma_foreign_key_list(m.name) f ORDER BY m.name,f.id,f.seq;
         SELECT m.name,i.* FROM sqlite_schema m,pragma_index_xinfo(m.name) i ORDER BY m.name,i.seqno;"
}

# Versions 2–4 added sync_mode before remote_identity and allowed only two
# policies. Restore both columns without replacing the referenced table.
legacy_repositories() {
    sql "ALTER TABLE repositories RENAME COLUMN sync_mode TO saved_mode;
         ALTER TABLE repositories RENAME COLUMN remote_identity TO saved_identity;
         ALTER TABLE repositories ADD COLUMN sync_mode TEXT NOT NULL DEFAULT 'none' CHECK(sync_mode IN ('none','ff-only'));
         ALTER TABLE repositories ADD COLUMN remote_identity TEXT NOT NULL DEFAULT '';
         UPDATE repositories SET sync_mode=saved_mode, remote_identity=saved_identity;
         ALTER TABLE repositories DROP COLUMN saved_mode;
         ALTER TABLE repositories DROP COLUMN saved_identity;"
}

mkdir empty
echo '{"version":1,"leases":{}}' >input.json
cat >invalid.json <<'JSON'
{"version":1,"leases":{"missing":{"state":"claimed","token":"  ","owner":"demo","task":"Check rollback",
 "claimed_at":"2020-03-04T10:12:34Z","updated_at":"2020-03-04T10:13:34Z"}}}
JSON
for v in 1 2 3 4; do
    export REPO_POOL="$tmp/v$v"
    db="$REPO_POOL/.repo-pool-bend/pool.db"
    repository "room$v"
    "$cli" init >/dev/null
    "$cli" repo add demo --sync none >/dev/null
    "$cli" repo add empty --sync none >/dev/null
    "$cli" checkout add demo "room$v" >/dev/null
    token=$("$cli" claim auto --repo demo --task upgrade | jq -er .token)
    "$cli" heartbeat "room$v" --token "$token" >/dev/null
    snapshot >fresh
    sql 'SELECT checkout,reservation_id,owner,token,task,claimed_at,updated_at,state,operation FROM leases;
         SELECT sequence,at,kind,checkout,reservation_id,owner,task,operation FROM events ORDER BY sequence;' >saved
    sql "PRAGMA user_version=$v;"
    if (( v < 4 )); then sql 'ALTER TABLE settings DROP COLUMN time_zone'; fi
    if (( v < 3 )); then
        sql 'DROP TABLE imports; ALTER TABLE events DROP COLUMN source_id; ALTER TABLE events DROP COLUMN source_json;'
    fi
    if (( v == 1 )); then
        sql 'ALTER TABLE repositories DROP COLUMN remote;
             ALTER TABLE repositories DROP COLUMN remote_identity;
             ALTER TABLE repositories DROP COLUMN sync_mode;
             ALTER TABLE leases DROP COLUMN error;
             ALTER TABLE leases DROP COLUMN pulled_at;
             ALTER TABLE events DROP COLUMN error;
             ALTER TABLE events DROP COLUMN head;'
    else
        legacy_repositories
    fi
    snapshot >old
    "$cli" doctor --sandbox --json | jq -e '.healthy and any(.checks[]; .capability=="marker_write" and .status=="ok")' >/dev/null
    [[ $(sql "PRAGMA user_version") == "$v" ]]
    snapshot | cmp old -
    "$cli" import input.json --repo empty --root empty --dry-run >/dev/null
    [[ $(sql 'PRAGMA user_version') == "$v" ]]
    snapshot | cmp old -
    for mode in --dry-run --legacy-stopped; do
        expect_error 2 invalid_import import invalid.json --repo empty --root empty "$mode"
        [[ $(sql 'PRAGMA user_version') == "$v" ]] || fail "rejected $mode upgraded v$v"
        snapshot | cmp old -
    done
    "$cli" import input.json --repo empty --root empty --legacy-stopped | jq -e '.dry_run==false' >/dev/null
    [[ $(sql 'PRAGMA user_version') == 5 && $(sql 'SELECT count(*) FROM imports') == 1 ]]
    "$cli" status | jq -e '.[0].status=="claimed"' >/dev/null
    [[ $(sql 'PRAGMA user_version') == 5 && -z $(sql 'PRAGMA foreign_key_check') ]]
    snapshot | cmp fresh -
    sql 'SELECT checkout,reservation_id,owner,token,task,claimed_at,updated_at,state,operation FROM leases;
         SELECT sequence,at,kind,checkout,reservation_id,owner,task,operation FROM events ORDER BY sequence;' | cmp saved -
    "$cli" release "room$v" --token "$token" >/dev/null
    [[ $(sql 'SELECT max(sequence) FROM events') == 5 ]]
    echo "PASS v$v preview and rejection rollback, v5 import, schema equivalence and lease continuity"
done

# A v4 pool can also have the optional private session table. Exercise a
# normal upgrade on status after a rejected import into another repository.
booking_rows() {
    sql 'SELECT name,base_branch,remote,sync_mode,remote_identity FROM repositories ORDER BY name;
         SELECT * FROM checkouts;
         SELECT * FROM leases;
         SELECT * FROM sessions;
         SELECT * FROM events ORDER BY sequence;'
}
export REPO_POOL="$tmp/session-pool"
db="$REPO_POOL/.repo-pool-bend/pool.db"
repository seed
git clone -q --bare seed server.git
git clone -q server.git guest
"$cli" init >/dev/null
"$cli" repo add demo --sync ff-only >/dev/null
"$cli" repo add empty --sync none >/dev/null
"$cli" checkout add demo guest >/dev/null
"$cli" book upgrade --repo demo >booking
[[ $(sql 'SELECT count(*) FROM sessions') == 1 ]]
snapshot >fresh
booking_rows >booked
legacy_repositories
sql 'PRAGMA user_version=4'
snapshot >old
expect_error 2 invalid_import import invalid.json --repo empty --root empty --legacy-stopped
[[ $(sql 'PRAGMA user_version') == 4 && $(sql 'SELECT count(*) FROM imports') == 0 ]]
snapshot | cmp old -
booking_rows | cmp booked -

# All clients have exited. Save the private pool and external clone together.
mkdir -m 700 backup
cp -a -- "$REPO_POOL" guest backup/
"$cli" status --json | jq -e '.[0].status=="claimed" and .[0].git.sync_mode=="ff-only"' >/dev/null
[[ $(sql 'PRAGMA user_version') == 5 && -z $(sql 'PRAGMA foreign_key_check') ]]
snapshot | cmp fresh -
booking_rows | cmp booked -

# Restore at the original absolute paths, never overlaying a newer WAL.
mv "$REPO_POOL" upgraded
mv guest upgraded-guest
cp -a -- backup/session-pool "$REPO_POOL"
cp -a -- backup/guest guest
[[ $(sql 'PRAGMA user_version; PRAGMA integrity_check; PRAGMA foreign_key_check') == $'4\nok' ]]
snapshot | cmp old -
booking_rows | cmp booked -
"$cli" doctor --json | jq -e '.healthy' >/dev/null
[[ $(sql 'PRAGMA user_version') == 5 && -z $(sql 'PRAGMA foreign_key_check') ]]
snapshot | cmp fresh -
booking_rows | cmp booked -
"$cli" resume | jq -e --slurpfile old booking '.checkout=="guest" and .state=="claimed" and
    .path==$old[0].path and .reservation_id==$old[0].reservation_id' >/dev/null
git -C seed commit -q --allow-empty -m advance
git -C seed push -q "$tmp/server.git" main
"$cli" leave | jq -e '.checkout=="guest" and .status=="free"' >/dev/null
[[ $(git -C guest rev-parse HEAD) == "$(git -C seed rev-parse HEAD)" ]]
[[ $(sql 'SELECT count(*) FROM sessions') == 0 && $(sql 'SELECT count(*) FROM leases') == 0 ]]
echo 'PASS v4 import rollback, status upgrade, cold restore, session continuity and ff-only return'
