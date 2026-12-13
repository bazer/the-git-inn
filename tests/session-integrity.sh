#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository local
echo tracked >local/notes
git -C local add notes
git -C local commit -qm base
"$cli" init >/dev/null
"$cli" repo add backend --sync none >/dev/null
"$cli" checkout add backend local >/dev/null
"$cli" book first >/dev/null
sql 'CREATE TABLE previous AS SELECT * FROM sessions'
"$cli" leave >/dev/null
"$cli" book second --session second >/dev/null
sql 'CREATE TABLE current AS SELECT * FROM sessions; DELETE FROM sessions'
expect_error 3 no_session resume --session second
expect_error 3 session_changed book second --session second
sql 'INSERT INTO sessions SELECT * FROM previous'
expect_error 3 session_changed retry
expect_error 3 session_changed resume
expect_error 3 session_changed leave
[[ $(sql 'SELECT task FROM leases') == second ]]
sql 'DELETE FROM sessions; INSERT INTO sessions SELECT * FROM current'
for field in pool_id root repository reservation_id; do
    sql "UPDATE sessions SET $field='wrong'"
    expect_error 3 session_changed leave --session second
    sql "UPDATE sessions SET $field=(SELECT $field FROM current)"
done
echo 'PASS missing, stale and inconsistent bindings cannot authorize changes'

export CODEX_THREAD_ID=second
echo modified >local/notes
expect_error 4 release_blocked leave
expect_error 4 session_pending resume
jq -e '.error.details.reservation | .state=="blocked" and .operation=="release"
    and .error=="dirty_checkout" and (has("token")|not)' err >/dev/null
[[ $(cat local/notes) == modified ]]
git -C local switch -qc private
git -C local rm -q -f notes
echo notes >local/.gitignore
git -C local add .gitignore
git -C local commit -qm private
echo precious >local/notes
expect_error 4 release_blocked retry
[[ $(cat local/notes) == precious && $(git -C local branch --show-current) == private ]]
mv local/notes preserved
"$cli" retry | jq -e '.status=="free"' >/dev/null
[[ $(cat local/notes) == tracked ]]
echo 'PASS tracked edits and ignored collisions block session return'
