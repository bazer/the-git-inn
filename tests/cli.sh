#!/usr/bin/env bash
set -euo pipefail
root=$(realpath "$(dirname "$0")/..")
source "$root/tests/fixture.sh"

"$cli" -h >help
python3 "$root/tests/completions.py" "$root"

repository seed
"$cli" setup seed --repo demo --rooms 1 --sync none >/dev/null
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
reject expand --rooms 2 --source 'seed?synthetic'
reject expand --rooms 1 --source 'seed#synthetic'
reject instructions --repo 'invalid/name'

# Check precedence and option placement with a real booking on the old pool.
"$cli" --session explicit --pool "$REPO_POOL" book --repo demo task --json >lease
jq -e '.owner == "explicit" and .state == "claimed" and (has("token") | not)' lease >/dev/null
[[ $(sql 'PRAGMA user_version') == 5 ]]
"$cli" leave --session explicit >/dev/null
"$cli" --json repo --pool "$REPO_POOL" set-sync demo --dry-run none >/dev/null
echo 'PASS CLI validation and migration'
