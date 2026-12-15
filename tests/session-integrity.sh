#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository local
echo tracked >local/notes
git -C local add notes
git -C local commit -qm base
register_room local --repo backend --sync none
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

# A manual reservation from an older client has no binding. Even once
# the collision is gone, matching its owner must not finish the return.
sql 'CREATE TABLE pending AS SELECT * FROM leases; DELETE FROM sessions'
expect_error 3 session_changed book second
expect_error 3 no_session leave
expect_error 3 no_session retry
[[ $(sql 'SELECT count(*) FROM sessions') == 0 ]]
[[ $(sql 'SELECT count(*) FROM (SELECT * FROM pending INTERSECT SELECT * FROM leases)') == 1 ]]
"$cli" status --json >status
"$cli" history --details --json >history
jq -e '.[0].status=="blocked" and .[0].lease.owner=="second" and .[0].note=="unverified_session"' status >/dev/null
"$cli" status --table --width 150 | grep -q "Unverified session"
jq -e 'any(.[]; .event=="blocked" and .owner=="second")' history >/dev/null
jq -se 'all(.. | objects; has("token") | not)' status history >/dev/null
if grep -Fq -f <(sql 'SELECT token FROM pending') status history; then
    fail 'unbound reservation token exposed'
fi
echo 'PASS unbound reservations remain private and cannot be adopted or returned by owner name'

sql 'INSERT INTO sessions SELECT * FROM current'
"$cli" retry | jq -e '.status=="free"' >/dev/null
[[ $(cat local/notes) == tracked ]]
echo 'PASS tracked edits and ignored collisions block session return'

# Fail after Git, first while recording the final event, then at COMMIT.
# Keep a private SQL snapshot so the entire binding (including its secret)
# can be compared without printing it or passing it on the command line.
sql "CREATE TRIGGER stop_claim BEFORE INSERT ON events WHEN NEW.kind='claimed'
     BEGIN SELECT RAISE(ABORT,'stop claim'); END"
expect_error 1 sqlite_error book rollback
[[ $(sql 'SELECT state FROM leases') == claiming ]]
sql 'DROP TRIGGER stop_claim; CREATE TABLE original AS SELECT * FROM sessions'
[[ $(sql 'SELECT count(*) FROM original') == 1 ]]
"$cli" retry | jq -e '.state=="claimed" and .task=="rollback" and (has("token")|not)' >/dev/null
[[ $(sql 'SELECT count(*) FROM (SELECT * FROM original INTERSECT SELECT * FROM sessions)') == 1 ]]
sql "CREATE TABLE deferred_failure(id TEXT REFERENCES leases(reservation_id) DEFERRABLE INITIALLY DEFERRED);
     CREATE TRIGGER stop_release AFTER INSERT ON events WHEN NEW.kind='released'
     BEGIN INSERT INTO deferred_failure VALUES(NEW.reservation_id); END"
expect_error 1 sqlite_error leave
[[ $(sql 'SELECT state FROM leases') == releasing ]]
[[ $(sql 'SELECT count(*) FROM (SELECT * FROM original INTERSECT SELECT * FROM sessions)') == 1 ]]
[[ $(sql "SELECT count(*) FROM events JOIN original USING(reservation_id) WHERE kind='released'") == 0 ]]
# Session completion must explicitly apply the model's removal before the
# lease is deleted. The foreign key cascade is only a legacy fallback.
sql "DROP TRIGGER stop_release;
     CREATE TRIGGER check_removal BEFORE DELETE ON leases
     WHEN EXISTS(SELECT 1 FROM sessions WHERE reservation_id=OLD.reservation_id)
     BEGIN SELECT RAISE(ABORT,'binding still present'); END"
"$cli" retry | jq -e '.status=="free"' >/dev/null
[[ $(sql 'SELECT count(*) FROM sessions') == 0 ]]
[[ $(sql "SELECT count(*) FROM events JOIN original USING(reservation_id) WHERE kind='released'") == 1 ]]
echo 'PASS failed final event and failed release commit preserve the binding for retry'
