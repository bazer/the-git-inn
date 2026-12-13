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
