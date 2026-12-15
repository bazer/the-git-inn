#!/usr/bin/env bash
set -euo pipefail
example=$(realpath "$(dirname "$0")/../examples/t3-room.sh")
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed server.git
"$cli" pool create "$tmp/server.git" 2 --repo demo >/dev/null
mkdir bin
ln -s "$cli" bin/git-inn
export PATH="$tmp/bin:$PATH"
cd "$REPO_POOL"
pool=$PWD
[[ ! -e .git ]]
for worker in red blue; do
    "$cli" book "$worker" --session "$worker" --json >"$tmp/$worker"
    dir=$(jq -er 'select(.state=="claimed") | .path' "$tmp/$worker")
    [[ $("$cli" --pool "$pool" room --session "$worker" --path) == "$dir" ]]
    git -C "$dir" switch -qc "topic/$worker"
    git -C "$dir" commit -q --allow-empty -m "$worker"
done
red=$(jq -er .path "$tmp/red")
blue=$(jq -er .path "$tmp/blue")
[[ $red != "$blue" && $(git -C "$red" remote get-url origin) == "$(git -C "$blue" remote get-url origin)" ]]

# Simulate selecting a repository row by path, with another session in the environment.
pick() {
    CODEX_THREAD_ID=blue REPO_POOL=/missing GIT_TRACE="$tmp/trace" \
        bash "$example" "$pool" "$@" >"$tmp/result" 2>"$tmp/errors"
}
reject() {
    if pick "$@"; then fail 'unexpected target'; fi
    [[ ! -s $tmp/result ]] || fail 'output on failure'
    if grep -Fq SECRET "$tmp/errors"; then fail 'private diagnostic'; fi
}
check_pick() {
    local worker=$1 dir=$2
    pick "$worker" "${dir##*/}" demo "$dir" "topic/$worker"
    jq -e --arg dir "$dir" --arg branch "topic/$worker" --arg head "$(git -C "$dir" rev-parse HEAD)" '
        . == {checkout:($dir|split("/")|last), path:$dir, repository:"demo",
              branch:$branch, base:"main", head:$head}' "$tmp/result" >/dev/null
    while read -r token; do
        if grep -Fq "$token" "$tmp/result" "$tmp/errors"; then fail 'credential leaked'; fi
    done < <(sql 'SELECT token FROM leases')
}

before=$(sql .dump | sha256sum)
GIT_DIR="$blue/.git" GIT_WORK_TREE="$blue" pick red "${red##*/}" demo "$red" topic/red
check_pick red "$red"
(cd "$red" && check_pick blue "$blue")
reject red "${red##*/}" demo "$blue" topic/red
reject blue "${blue##*/}" demo "$red" topic/red
reject '' "${blue##*/}" demo "$blue" topic/blue
reject missing "${red##*/}" demo "$red" topic/red
reject red other demo "$red" topic/red
reject red "${red##*/}" other "$red" topic/red
reject red "${red##*/}" demo "$red" topic/red extra
[[ $(sql .dump | sha256sum) == "$before" ]]
echo 'PASS explicit sessions and manual path selection across clones of one upstream'

red_pick=(red "${red##*/}" demo "$red" topic/red)
reviewed=$(git -C "$red" rev-parse HEAD)
pick "${red_pick[@]}" "$reviewed"
# A similarly named tag can satisfy rev-parse even when the branch is gone.
git -C "$red" tag refs/heads/topic/red "$reviewed"
git -C "$red" update-ref -d refs/heads/topic/red
reject "${red_pick[@]}" "$reviewed"
git -C "$red" update-ref -d refs/tags/refs/heads/topic/red
git -C "$red" update-ref refs/heads/topic/red "$reviewed"
git -C "$red" commit -q --allow-empty -m moved
reject "${red_pick[@]}" "$reviewed"
check_pick red "$red"
git -C "$red" switch -qc topic/blue
reject "${red_pick[@]}"
reject red "${red##*/}" demo "$blue" topic/blue
git -C "$red" switch -q main
reject red "${red##*/}" demo "$red" main
git -C "$red" switch -q --detach
reject "${red_pick[@]}"
git -C "$red" switch -q topic/red
git -C "$red" remote set-url origin https://SECRET@github.com/other/demo.git
reject "${red_pick[@]}"
git -C "$red" remote set-url origin "$tmp/server.git"
saved=$(sql "SELECT updated_at FROM leases WHERE owner='red'")
sql "UPDATE leases SET updated_at=1 WHERE owner='red'"
reject "${red_pick[@]}"
sql "UPDATE leases SET updated_at=$saved WHERE owner='red';
     ALTER TABLE sessions RENAME TO original;
     CREATE TABLE sessions AS SELECT * FROM original;
     INSERT INTO sessions SELECT * FROM original WHERE session='red'"
reject "${red_pick[@]}"
sql "DROP TABLE sessions; ALTER TABLE original RENAME TO sessions"
check_pick red "$red"
touch "$red/unsaved"
expect_error 4 release_blocked leave --session red
reject "${red_pick[@]}"
rm "$red/unsaved"
"$cli" retry --session red >/dev/null
reject "${red_pick[@]}"
check_pick blue "$blue"
echo 'PASS fresh validation rejects detached, changed, stale, ambiguous, blocked and returned rooms'

# Switch HEAD after reading the expected branch but before returning its tip.
REAL_GIT=$(command -v git)
export REAL_GIT
cat >"$tmp/bin/git" <<'SH'
#!/usr/bin/env bash
set -eu
"$REAL_GIT" "$@"
if [[ ${3:-} == show-ref && ${6:-} == refs/heads/topic/blue ]]; then
    "$REAL_GIT" -C "$2" symbolic-ref HEAD refs/heads/main
fi
SH
chmod +x "$tmp/bin/git"
reject blue "${blue##*/}" demo "$blue" topic/blue
rm "$tmp/bin/git"
[[ $(git -C "$blue" symbolic-ref HEAD) == refs/heads/main ]]
git -C "$blue" symbolic-ref HEAD refs/heads/topic/blue

# Make the booked branch point at a real commit available only on the server.
server="$tmp/server.git"
tip=$(git -C "$server" commit-tree 'main^{tree}' -p main -m unpublished)
git -C "$server" update-ref refs/heads/main "$tip"
git -C "$blue" config remote.origin.promisor true
printf '%s\n' "$tip" >"$blue/.git/refs/heads/topic/blue"
reject blue "${blue##*/}" demo "$blue" topic/blue
[[ ! -s $tmp/errors ]] || fail 'private Git diagnostic'
git -C "$blue" config --unset remote.origin.promisor
if git -C "$blue" cat-file -e "$tip"; then
    fail 'downloaded a missing commit'
fi
if grep -Eq ' (fetch|fetch-pack|upload-pack)( |$)' "$tmp/trace"; then fail 'lookup fetched'; fi
echo 'PASS branch switches and missing promisor commits produce no target or fetch'
