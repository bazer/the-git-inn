#!/usr/bin/env bash
set -euo pipefail
interactive=$(realpath "$(dirname "$0")/cleanup.py")
source "$(dirname "$0")/fixture.sh"

repository seed
git -C seed commit -qm second --allow-empty
"$cli" pool create "$tmp/seed" 2 --repo demo >/dev/null
python3 "$interactive" "$cli"
a=pool/repo-0
b=pool/repo-1
base=$(git -C "$a" rev-parse main)
tip=$(git -C "$a" rev-parse main~)
ref=refs/heads/topic/nested
item=(repo-0 "$ref" "$tip")
git -C "$a" branch topic/nested "$tip"
git -C "$a" branch keep "$tip"
git -C "$a" switch -qc private
git -C "$a" commit -qm unpublished --allow-empty
private=$(git -C "$a" rev-parse HEAD)
git -C "$a" switch -q main
git -C "$b" branch topic/nested "$tip"
snapshot() {
    sql .dump
    find pool -type f -printf '%i %T@ %p\n' | sort
    find pool -type f -print0 | sort -z | xargs -0 sha256sum
}
remove() { "$cli" maintenance remove "$@" --json; }
protected() {
    remove --apply "${item[@]}" >result
    jq -e '.skipped|length==1' result >/dev/null
    [[ $(git -C "$a" rev-parse "$ref") == "$tip" ]]
}
snapshot >before
expect_error 2 usage maintenance remove
expect_error 2 usage maintenance remove repo-0 topic/nested
expect_error 2 usage maintenance remove --apply repo-0 topic/nested
expect_error 2 usage maintenance remove "${item[@]}"
expect_error 2 usage maintenance remove --apply --dry-run "${item[@]}"
expect_error 2 usage maintenance remove --apply "${item[@]}" repo-0 "$ref"
expect_error 2 usage maintenance remove --apply "${item[@]}" "${item[@]}"
expect_error 2 usage maintenance remove --apply repo-0 refs/remotes/origin/main "$base"
expect_error 2 usage maintenance remove --apply repo-0 "$ref" "${tip:0:8}"
remove --dry-run "${item[@]}" repo-1 "$ref" "$tip" | jq -e '.planned|length==2' >/dev/null
snapshot >after
diff -u before after
echo 'PASS explicit, unique and complete selection with read-only dry run'

remove --apply repo-0 refs/heads/main "$base" repo-0 refs/heads/private "$private" repo-0 "$ref" "$base" |
    jq -e '[.skipped[].reason]==["base","unmerged","tip_changed"]' >/dev/null
git -C "$a" symbolic-ref refs/heads/alias "$ref"
protected
git -C "$a" symbolic-ref --delete refs/heads/alias
for alias in ORIG_HEAD REVIEW; do
    git -C "$a" symbolic-ref "$alias" "$ref"
    for mode in --dry-run --apply; do
        remove "$mode" "${item[@]}" | jq -e '.skipped[0].reason=="symbolic"' >/dev/null
        [[ $(git -C "$a" symbolic-ref "$alias") == "$ref" ]]
        [[ $(git -C "$a" rev-parse "$ref") == "$tip" ]]
    done
    git -C "$a" symbolic-ref --delete "$alias"
done
git -C "$a" worktree add -q "$tmp/linked" topic/nested
protected
git -C "$a" worktree remove "$tmp/linked"
git -C "$a" switch -q topic/nested
protected
git -C "$a" switch -q main
for f in .git/index.lock .git/refs/heads/keep.lock .git/MERGE_HEAD dirty; do
    echo preserve >"$a/$f"
    protected
    [[ $(cat "$a/$f") == preserve ]]
    rm "$a/$f"
done
git -C "$a" config branch.main.merge refs/heads/wrong
protected
git -C "$a" config branch.main.merge refs/heads/main
marker=$a/.git/repo-pool-bend.db
sqlite3 "$marker" "UPDATE location SET root='wrong'"
protected
sqlite3 "$marker" "UPDATE location SET root='$REPO_POOL'"
"$cli" book work >/dev/null
sql 'UPDATE leases SET updated_at=1'
protected
[[ $(sql 'SELECT updated_at FROM leases') == 1 ]]
"$cli" resume >/dev/null
"$cli" leave >/dev/null
echo 'PASS reserved, stale, changed, busy, dirty, checked-out and unmerged refs survive'

# Inject changes after the last inspection, at the Git transaction boundary.
export REAL_GIT=$(command -v git) BARRIER="$tmp" BASE="$base" TOPIC="$ref" TIP="$tip"
mkdir shim
cat >shim/git <<'GIT'
#!/usr/bin/env bash
set -eu
if [[ ${RACE:-} == probe && $3 == for-each-ref && -f $2/.git/HEAD.lock ]]; then
    touch "$BARRIER/probed"
    exit 1
fi
if [[ " $* " == *" update-ref --stdin "* ]]; then
    case ${RACE:-} in
        noisy) head -c 262144 /dev/zero >&2 ;;
        broken) printf 'start: ok\nprepare: ok\n'; exit 0 ;;
        bad-ack) printf 'start: ok\nprepare: no\n'; cat >"$BARRIER/rest"; exit 0 ;;
        failed-exit)
            printf 'start: ok\nprepare: ok\n'
            cat >/dev/null
            printf 'commit: ok\n'
            exit 1 ;;
        stuck)
            touch "$BARRIER/stalled"
            trap '' TERM
            exec sleep 60 ;;
        move) "$REAL_GIT" -C "$2" update-ref "$TOPIC" "$BASE" ;;
        base) "$REAL_GIT" -C "$2" update-ref refs/heads/main "$TIP" ;;
        tracking) "$REAL_GIT" -C "$2" update-ref refs/remotes/origin/main "$TIP" ;;
        switch) "$REAL_GIT" -C "$2" switch -q same ;;
        switch-base)
            "$REAL_GIT" -C "$2" switch -q other
            "$REAL_GIT" -C "$2" branch -f main main~ ;;
        alias) "$REAL_GIT" -C "$2" symbolic-ref "$TOPIC" refs/heads/keep ;;
        pause)
            touch "$BARRIER/ready"
            for i in {1..1200}; do
                [[ -d $BARRIER ]] || exit 1
                [[ ! -e $BARRIER/go ]] || break
                sleep 0.05
            done
            [[ -e $BARRIER/go ]] || exit 1 ;;
    esac
fi
exec "$REAL_GIT" "$@"
GIT
# Keep the real supervisor and kill escalation. Shorten the stall fixture
# and allow a cold compiler to start the competing book in the pause case.
export REAL_TIMEOUT=$(command -v timeout)
cat >shim/timeout <<'TIMEOUT'
#!/usr/bin/env bash
set -eu
if [[ ${RACE:-} == stuck && $1 == --kill-after=1s && $2 == 15s ]]; then
    shift 2
    exec "$REAL_TIMEOUT" --kill-after=1s 1s "$@"
fi
if [[ ${RACE:-} == pause && $1 == --kill-after=1s && $2 == 15s ]]; then
    shift 2
    exec "$REAL_TIMEOUT" --kill-after=1s 90s "$@"
fi
exec "$REAL_TIMEOUT" "$@"
TIMEOUT
chmod +x shim/git shim/timeout
export PATH="$tmp/shim:$PATH"
git -C "$a" branch same main
git -C "$a" branch other main
for race in move base tracking switch switch-base alias probe broken bad-ack failed-exit stuck; do
    target=("${item[@]}")
    if [[ $race == switch || $race == switch-base ]]; then target=(repo-0 refs/heads/same "$base"); fi
    rc=0
    RACE=$race "$REAL_TIMEOUT" -k 2s 45s "$cli" maintenance remove --apply "${target[@]}" --json >result || rc=$?
    flock -w 2 "$marker" true || fail "marker still held after $race"
    [[ $rc == 4 ]] && jq -e '.failed|length==1' result >/dev/null || fail "unguarded $race"
    if [[ $race == switch-base ]]; then
        [[ $(git -C "$a" branch --show-current) == other ]]
        [[ $(git -C "$a" rev-parse main) == "$tip" ]]
    elif [[ $race == alias ]]; then
        [[ $(git -C "$a" symbolic-ref "$ref") == refs/heads/keep ]]
        [[ $(git -C "$a" rev-parse keep) == "$tip" ]]
        git -C "$a" symbolic-ref --delete "$ref"
        git -C "$a" update-ref "$ref" "$tip"
    elif [[ $race == move ]]; then
        [[ $(git -C "$a" rev-parse "$ref") == "$base" ]]
        git -C "$a" update-ref "$ref" "$tip"
    fi
    [[ $(git -C "$a" rev-parse "$ref") == "$tip" ]]
    [[ $(git -C "$a" rev-parse same) == "$base" ]]
    git -C "$a" switch -q main
    git -C "$a" update-ref refs/heads/main "$base"
    git -C "$a" update-ref refs/remotes/origin/main "$base"
done
[[ -f stalled ]] || fail "stalled transaction never started"
[[ -f rest ]] || fail "missing invalid acknowledgement fixture"
if grep -qx commit rest; then fail 'committed after invalid acknowledgement'; fi
[[ -f probed ]] || fail 'missing probe under HEAD lock'
literal='refs/heads/quoted-$(false);$USER'
git -C "$a" update-ref "$literal" "$base"
RACE=noisy remove --apply repo-0 "$literal" "$base" | jq -e --arg ref "$literal" '.removed[0].ref==$ref' >/dev/null
[[ $(git -C "$a" symbolic-ref HEAD) == refs/heads/main ]]
echo 'PASS Git transaction refuses moved tip, base, tracking ref and same-tip switches or aliases'

# The checkout gate excludes booking while Git runs. Kill only the CLI.
RACE=pause "$cli" maintenance remove --apply "${item[@]}" >paused &
worker=$!
for i in {1..1200}; do [[ ! -e ready ]] || break; sleep 0.05; done
[[ -e ready ]] || fail 'transaction never started'
"$cli" book parallel | jq -e '.checkout=="repo-1"' >/dev/null
kill -KILL "$worker"
wait "$worker" 2>/dev/null || [[ $? == 137 ]]
flock -w 5 "$marker" true
touch go
[[ $(git -C "$a" rev-parse "$ref") == "$tip" ]]
"$cli" leave >/dev/null
sql .dump >before
git -C "$a" switch -q keep
git -C "$a" pack-refs --all
# Both traditional and config-based transaction hooks must stay disabled.
mkdir hooks
printf '%s\n' '#!/bin/sh' 'touch "$BARRIER/hook-ran"' 'exit 1' >hooks/reference-transaction
chmod +x hooks/reference-transaction
git -C "$a" config core.hooksPath "$tmp/hooks"
git -C "$a" config hook.fixture.event reference-transaction
git -C "$a" config hook.fixture.command 'touch "$BARRIER/hook-ran" && exit 1'
remove --apply "${item[@]}" repo-0 refs/heads/private "$private" >result
jq -e '.removed[0].ref=="refs/heads/topic/nested" and .skipped[0].reason=="unmerged"' result >/dev/null
remove --apply "${item[@]}" | jq -e '.skipped[0].reason=="missing"' >/dev/null
[[ ! -e hook-ran ]] || fail "ambient transaction hook ran"
if git -C "$a" show-ref --verify --quiet "$ref"; then fail 'topic still present'; fi
[[ $(git -C "$b" rev-parse "$ref") == "$tip" ]]
[[ $(git -C "$a" rev-parse keep) == "$tip" ]]
[[ $(git -C "$a" rev-parse private) == "$private" ]]
[[ $(git -C "$a" rev-parse main) == "$base" ]]
[[ $(git -C "$a" rev-parse origin/main) == "$base" ]]
[[ $(git -C "$a" branch --show-current) == keep ]]
sql .dump | cmp before -
echo 'PASS simultaneous booking, interruption, packed deletion, retry and isolation'
