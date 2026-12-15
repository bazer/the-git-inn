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
    register_room "room$v" --repo demo --sync none
    sql "INSERT INTO repositories(name,base_branch) VALUES('empty','main')"
    "$cli" book upgrade --repo demo >/dev/null
    "$cli" resume >/dev/null
    # Historical manual leases have no private session binding.
    sql 'DROP TABLE sessions'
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
    "$cli" --pool "$REPO_POOL" pool import input.json --repo empty --root empty >/dev/null
    [[ $(sql 'PRAGMA user_version') == "$v" ]]
    snapshot | cmp old -
    for mode in preview cutover; do
        options=()
        if [[ $mode == cutover ]]; then options+=(--legacy-stopped); fi
        expect_error 2 invalid_import --pool "$REPO_POOL" pool import invalid.json --repo empty --root empty "${options[@]}"
        [[ $(sql 'PRAGMA user_version') == "$v" ]] || fail "rejected $mode upgraded v$v"
        snapshot | cmp old -
    done
    "$cli" --pool "$REPO_POOL" pool import input.json --repo empty --root empty --legacy-stopped | jq -e '.dry_run==false' >/dev/null
    [[ $(sql 'PRAGMA user_version') == 5 && $(sql 'SELECT count(*) FROM imports') == 1 ]]
    "$cli" status | jq -e '.[0].status=="claimed"' >/dev/null
    [[ $(sql 'PRAGMA user_version') == 5 && -z $(sql 'PRAGMA foreign_key_check') ]]
    snapshot | cmp fresh -
    sql 'SELECT checkout,reservation_id,owner,token,task,claimed_at,updated_at,state,operation FROM leases;
         SELECT sequence,at,kind,checkout,reservation_id,owner,task,operation FROM events ORDER BY sequence;' | cmp saved -
    expect_error 3 no_session leave
    expect_error 3 session_changed book upgrade --repo demo
    expect_error 3 no_checkout book unrelated --repo demo --session stranger
    [[ $(sql 'SELECT max(sequence) FROM events') == 3 && $(sql 'SELECT count(*) FROM leases') == 1 ]]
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
register_room guest --repo demo --sync both
# Simulate the original spelling stored by a v4 client.
sql "UPDATE repositories SET sync_mode='ff-only';
     INSERT INTO repositories(name,base_branch) VALUES('empty','main')"
"$cli" book upgrade --repo demo >booking
[[ $(sql 'SELECT count(*) FROM sessions') == 1 ]]
snapshot >fresh
booking_rows >booked
legacy_repositories
sql 'PRAGMA user_version=4'
snapshot >old
expect_error 2 invalid_import --pool "$REPO_POOL" pool import invalid.json --repo empty --root empty --legacy-stopped
[[ $(sql 'PRAGMA user_version') == 4 && $(sql 'SELECT count(*) FROM imports') == 0 ]]
snapshot | cmp old -
booking_rows | cmp booked -

# All clients have exited. Save the private pool and external clone together.
mkdir -m 700 backup
cp -a -- "$REPO_POOL" guest backup/
"$cli" status --json | jq -e '.[0].status=="claimed" and .[0].git.sync_mode=="both"' >/dev/null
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
