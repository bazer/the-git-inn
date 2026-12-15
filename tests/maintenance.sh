#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
echo tracked >seed/data
git -C seed add data
git -C seed commit -qm second
"$cli" pool create "$tmp/seed" 2 --repo backend >/dev/null
# Keep an empty legacy repository to exercise the report filter.
sql "INSERT INTO repositories(name,base_branch) VALUES('other','main')"
human_report() {
    CLI="$cli" script -qec '"$CLI" maintenance' /dev/null </dev/null
}
a=pool/repo-0
b=pool/repo-1
git -C "$a" branch merged HEAD~
git -C "$a" switch -qc private
git -C "$a" commit -qm unpublished --allow-empty
git -C "$a" switch -q main
git -C "$b" switch -qc working
snapshot() {
    sql .dump
    sql 'PRAGMA user_version'
    find pool -type f -printf '%i %T@ %p\n' | sort
    find pool -type f -print0 | sort -z | xargs -0 sha256sum
}
sql 'PRAGMA user_version=4'
snapshot >before
GIT_TRACE="$tmp/trace" "$cli" maintenance --json >first
human_report >human
"$cli" maintenance --repo backend --json >second
cmp first second
snapshot >after
diff -u before after
! grep -q 'git fetch' trace || fail fetch
grep -q 'refs/heads/merged .* fully_merged' human
jq -e '.rooms | length==2 and all(.git.comparison_ref=="refs/heads/main" and .git.upstream=="refs/remotes/origin/main")
    and ([.[].git.branches[] | select(.candidate) | .ref]==["refs/heads/merged"])
    and any(.[0].git.branches[]; .ref=="refs/heads/private" and .reason=="unmerged")
    and any(.[1].git.branches[]; .ref=="refs/heads/working" and .reason=="checked_out")' first >/dev/null
"$cli" maintenance --repo other --json | jq -e '.rooms==[]' >/dev/null
expect_error 2 usage maintenance clean
expect_error 2 usage maintenance --show-tokens
[[ $(sql 'PRAGMA user_version') == 4 ]]
echo 'PASS repeated local preview preserves schema, refs, markers, index and working trees'

protected() {
    "$cli" maintenance --json >protected.json 2>diagnostics
    jq -e '.rooms[0].git | .comparison_ref==null and .branches==[]' protected.json >/dev/null
    ! grep -q SECRET protected.json diagnostics || fail 'private output'
}

# A byte sequence that is not UTF-8 can decode to the very same text
# as a different, valid branch containing a replacement character.
bad=$'alias-\xff'
valid=$'alias-\xef\xbf\xbd'
git -C "$a" branch "$valid" private
git -C "$a" branch "$bad" main
protected
git -C "$a" update-ref -d "refs/heads/$bad"
git -C "$a" update-ref -d "refs/heads/$valid"
for unsafe in $'bidi-\xe2\x80\xae' $'control-\xc2\x9b'; do
    git -C "$a" branch "$unsafe" main
done
human_report >human
! grep -Eq 'bidi-|control-' human || fail 'terminal control in preview'
git -C "$a" update-ref -d $'refs/heads/bidi-\xe2\x80\xae'
git -C "$a" update-ref -d $'refs/heads/control-\xc2\x9b'
echo 'PASS ambiguous UTF-8 and terminal controls suppress branch output'

# Leave an actual transaction prepared across inspection. Compare all
# metadata before the writer itself aborts, including its lock files.
git -C "$a" branch nested/topic private
coproc WRITER { git -C "$a" update-ref --stdin; }
writer=$WRITER_PID
printf 'start\nupdate refs/heads/merged private\nupdate refs/heads/nested/topic main\nprepare\n' >&"${WRITER[1]}"
read -r start <&"${WRITER[0]}"
read -r prepared <&"${WRITER[0]}"
[[ $start == 'start: ok' && $prepared == 'prepare: ok' ]]
[[ -f $a/.git/refs/heads/merged.lock && -f $a/.git/refs/heads/nested/topic.lock ]]
snapshot >before
protected
snapshot >after
diff -u before after
printf 'abort\n' >&"${WRITER[1]}"
input=${WRITER[1]}
exec {input}>&-
wait "$writer"
echo 'PASS prepared loose ref updates stay protected'

# The commands create a sentinel outside the clone if Git runs them.
export SENTINEL="$tmp/SECRET-helper-ran"
echo 'data filter=convert' >"$a/.git/info/attributes"
echo unsaved >"$a/data"
touch -d '2 days ago' "$a/data"
git -C "$a" config filter.convert.clean 'touch "$SENTINEL"; cat'
snapshot >before
protected
GIT_CONFIG=/dev/null protected
snapshot >after
diff -u before after
[[ ! -e $SENTINEL ]]
# Positive controls prove that ordinary Git status would run each helper.
git -C "$a" status --porcelain >/dev/null
[[ -e $SENTINEL ]]
rm "$SENTINEL"
git -C "$a" config --unset filter.convert.clean
rm "$a/.git/info/attributes"
cp seed/data "$a/data"
cat >monitor <<'SH'
#!/bin/sh
touch "$SENTINEL"
SH
chmod +x monitor
export MONITOR="$tmp/monitor"
git -C "$a" config core.fsmonitor 'sh "$MONITOR"'
protected
[[ ! -e $SENTINEL ]]
git -C "$a" status --porcelain >/dev/null 2>&1
[[ -e $SENTINEL ]]
rm "$SENTINEL"
git -C "$a" config --unset core.fsmonitor
echo 'PASS external filters and filesystem monitors never run'

git -C "$a" branch -f merged private
git -C "$b" remote set-url origin https://SECRET@example.invalid/path
"$cli" maintenance --json >changed 2>diagnostics
! grep -q SECRET changed diagnostics || fail 'remote leaked'
jq -e 'all(.rooms[].git.branches[]; .candidate==false) and .rooms[1].git.reason=="remote_changed"' changed >/dev/null
git -C "$b" remote set-url origin "$tmp/seed"
git -C "$b" switch -q main
git -C "$b" commit -qm ahead --allow-empty
git -C "$a" config branch.main.merge refs/heads/wrong
"$cli" maintenance --json | jq -e '[.rooms[].git.reason]==["upstream_invalid","base_ahead"]' >/dev/null
git -C "$a" config branch.main.merge refs/heads/main
echo 'PASS moved tips, unpublished bases and changed upstreams stay protected'

# Keep the unpublished commit on a branch and make the second room
# available for inspection during a reservation in the first.
git -C "$b" switch -qc saved
git -C "$b" branch -f main origin/main
export BARRIER="$tmp" REAL_GIT=$(command -v git)
mkdir shim
cat >shim/git <<'SH'
#!/bin/bash
if [[ " $* " == *" --no-color "* && $2 == "$BARRIER/pool/repo-0" && -e "$BARRIER/final" ]]; then
    if [[ -e "$BARRIER/seen" ]]; then
        if [[ -e "$BARRIER/switch" ]]; then
            "$REAL_GIT" -C "$2" switch -q merged
        else
            touch "$2/.git/refs/heads/nested/topic.lock"
        fi
    fi
    touch "$BARRIER/seen"
fi
if [[ " $* " == *" --merged="* ]]; then
    if [[ -e "$BARRIER/move" ]]; then
        "$REAL_GIT" -C "$BARRIER/pool/repo-0" branch -f merged main
        exec "$REAL_GIT" "$@"
    fi
    if [[ -e "$BARRIER/racing" ]]; then
        touch "$BARRIER/go"
        for i in {1..200}; do
            [[ ! -e "$BARRIER/completed" ]] || break
            sleep 0.05
        done
    fi
fi
exec "$REAL_GIT" "$@"
SH
cat >shim/paused-upload-pack <<'SH'
#!/bin/bash
touch "$BARRIER/ready"
for i in {1..1800}; do
    if [[ -e "$BARRIER/go" ]]; then exec git-upload-pack "$@"; fi
    sleep 0.05
done
exit 1
SH
chmod +x shim/*
wait_file() {
    for i in {1..900}; do
        if [[ -e $1 ]]; then return; fi
        sleep 0.05
    done
    fail "timeout waiting for $1"
}
git -C "$a" config remote.origin.uploadpack paused-upload-pack
export PATH="$tmp/shim:$PATH" CODEX_THREAD_ID=SECRETworker
touch move
"$cli" maintenance --json | jq -e '.rooms[0].git | .reason=="unavailable_or_changed" and .branches==[]' >/dev/null
rm move
touch final switch
protected
[[ $(git -C "$a" branch --show-current) == merged ]]
git -C "$a" switch -q main
rm switch seen
protected
[[ -f $a/.git/refs/heads/nested/topic.lock ]]
rm final seen "$a/.git/refs/heads/nested/topic.lock"
echo 'PASS final walk detects same-tip HEAD switches and newly locked nested refs'
# Leave Git running after killing only its CLI, as in sessions.sh.
"$cli" book SECRETtask --repo backend >pending 2>pending.err &
worker=$!
wait_file ready
kill -KILL "$worker"
wait "$worker" 2>/dev/null || [[ $? == 137 ]]
"$cli" maintenance --json >orphan
jq -e '.rooms[0] | .state=="claiming" and .operation=="claim" and .git.branches==[]' orphan >/dev/null
if flock -n "$a/.git/repo-pool-bend.db" true; then fail 'Git no longer holds the marker'; fi
touch go
flock -w 15 "$a/.git/repo-pool-bend.db" true
# Let the booking finish while the preview inspects the other room.
# Start both source compilations outside the short Git inspection timeout.
rm ready go
touch racing
("$cli" retry >/dev/null && touch completed) &
worker=$!
wait_file ready
expect_error 3 pool_changed maintenance --repo backend
wait "$worker"
rm racing
echo 'PASS competing booking invalidates preview and surviving Git retains its reservation'

touch -d '2 days ago' pool/.repo-pool-bend/session-*.db
sql 'UPDATE leases SET updated_at=1'
echo SECRETwork >"$a/unsaved"
mv "$b" unavailable
snapshot >before
"$cli" maintenance --json >stale
human_report >human
snapshot >after
diff -u before after
jq -e '.locks.old==1 and .rooms[0].stale and .rooms[0].state=="claimed"
    and .rooms[1].git.reason=="unavailable_or_changed" and all(.rooms[]; .git.branches==[])' stale >/dev/null
if grep -Fq -e SECRET -e "$(sql 'SELECT token FROM leases')" -e "$tmp" stale human orphan; then fail leak; fi
"$cli" resume >/dev/null
expect_error 4 release_blocked leave
"$cli" maintenance --json | jq -e '.rooms[0] | .state=="blocked" and .operation=="release" and .git.branches==[]' >/dev/null
[[ $(cat "$a/unsaved") == SECRETwork ]]
echo 'PASS stale live owner, blocked return, missing clone, persistent locks and redaction'
