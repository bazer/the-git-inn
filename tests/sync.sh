#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

head_of() { git -C "$1" rev-parse HEAD; }
advance() {
    printf '%s\n' "$1" >seed/news
    git -C seed add news
    git -C seed commit -qm "$1"
    git -C seed push -q origin main
}
repository seed
git init -q --bare -b main upstream.git
git -C seed remote add origin "$tmp/upstream.git"
git -C seed push -q -u origin main
for c in c1 c2 c3; do git clone -q upstream.git "$c"; done
"$cli" init >/dev/null
"$cli" repo add backend | jq -e '.remote=="origin" and .sync_mode=="ff-only"' >/dev/null
"$cli" repo add backend --sync ff-only >/dev/null
expect_error 2 repo_exists repo add backend --sync none
expect_error 2 repo_exists repo add backend --remote other
expect_error 2 usage repo add broken --remote -f
repository plain
expect_error 2 remote_missing checkout add backend plain
"$cli" checkout add backend c1 >/dev/null
git -C c2 remote set-url origin ../upstream.git
"$cli" checkout add backend c2 >/dev/null
git -C c3 remote set-url origin "$tmp/other.git"
expect_error 2 remote_mismatch checkout add backend c3
[[ $(sql 'SELECT count(*) FROM checkouts') == 2 ]]
echo 'PASS remote registration, relative paths and conflicting settings'

old=$(head_of seed)
advance first
new=$(head_of seed)
git -C seed push -q origin main:unrelated
git -C c1 config fetch.prune true
git -C c1 config --add remote.origin.fetch '+refs/heads/unrelated:refs/heads/dont-touch'
"$cli" status | jq -e --arg old "$old" 'all(.[]; .status=="free" and .git.head==$old and .git.upstream_head==$old and .git.behind==0)' >/dev/null
[[ $(git -C c1 rev-parse origin/main) == "$old" ]]
git -C c2 fetch -q
"$cli" status | jq -e '.[1].git.behind==1 and .[1].git.ahead==0 and .[1].status=="free"' >/dev/null
"$cli" claim auto --task first >claim
token=$(jq -er 'select(.checkout=="c1" and .pulled_at!=null) | .token' claim)
[[ $(head_of c1) == "$new" && $(cat c1/news) == first ]]
if git -C c1 show-ref --verify --quiet refs/heads/dont-touch; then fail "unexpected fetch mapping"; fi
git -C c1 switch -qc feature
git -C c1 commit -qm saved --allow-empty
saved=$(head_of c1)
advance second
git -C c1 config branch.main.merge refs/heads/another
expect_error 4 release_blocked release c1 --token "$token"
jq -e '.error.details.reason=="upstream_invalid"' err >/dev/null
[[ $(git -C c1 branch --show-current) == feature ]]
git -C c1 config branch.main.merge refs/heads/main
"$cli" recover c1 --action release --token "$token" | jq -e --arg head "$(head_of seed)" '.head==$head and .status=="free"' >/dev/null
[[ $(head_of c1) == "$(head_of seed)" && $(git -C c1 rev-parse feature) == "$saved" ]]
"$cli" history c1 | jq -e --arg first "$new" '.[2].head==$first and .[1].error=="upstream_invalid" and .[0].event=="released"' >/dev/null
echo 'PASS local status, explicit fetch, fast-forward on claim and release, preserved feature'

# The old tracking ref is still present when the server drops its branch.
git -C upstream.git update-ref -d refs/heads/main
expect_error 4 claim_blocked claim auto --task vanished
token=$(jq -er '.error.details.reservation.token' err)
id=$(jq -er '.error.details.reservation.reservation_id' err)
"$cli" heartbeat c1 --token "$token" | jq -e '.error=="fetch_failed" and .state=="blocked"' >/dev/null
"$cli" status | jq -e '.[0].lease.error=="fetch_failed" and .[1].status=="free"' >/dev/null
git -C seed push -q origin main
"$cli" recover c1 --action claim --token "$token" | jq -e --arg id "$id" '.reservation_id==$id and .state=="claimed" and .error==null' >/dev/null
git -C c1 config remote.origin.uploadpack /nonexistent/git-inn-test
expect_error 4 release_blocked release c1 --token "$token"
jq -e '.error.details.reason=="fetch_failed"' err >/dev/null
git -C c1 config --unset remote.origin.uploadpack
"$cli" recover c1 --action release --token "$token" >/dev/null
echo 'PASS missing upstream, failed release and recovery with the original credentials'

git -C c1 config branch.main.remote other
expect_error 4 not_ready claim c1 --task wrong
git -C c1 config branch.main.remote origin
git -C c1 config --replace-all remote.origin.fetch '+refs/heads/*:refs/remotes/elsewhere/*'
"$cli" status | jq -e '.[0].note=="upstream_invalid" and .[0].lease==null' >/dev/null
git -C c1 config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
git -C c1 commit -qm unpublished --allow-empty
local_tip=$(head_of c1)
expect_error 4 not_ready claim c1 --task unpublished
jq -e '.error.details.reason=="base_ahead"' err >/dev/null
"$cli" status | jq -e '.[0].note=="base_ahead" and .[0].git.ahead==1 and .[0].lease==null' >/dev/null
"$cli" claim auto --prefer c1 --task fallback >claim
token=$(jq -er 'select(.checkout=="c2") | .token' claim)
"$cli" release c2 --token "$token" >/dev/null
[[ $(head_of c1) == "$local_tip" ]]
echo 'PASS upstream mapping, unpublished base commits and auto fallback'

# Git status is clean, but the upstream revision tracks an ignored file.
echo private >c2/.git/info/exclude
echo mine >c2/private
echo tracked >seed/private
git -C seed add private
advance collision
old=$(head_of c2)
expect_error 4 claim_blocked claim c2 --task ignored
token=$(jq -er '.error.details.reservation.token' err)
[[ $(head_of c2) == "$old" && $(cat c2/private) == mine ]]
mv c2/private saved
"$cli" recover c2 --action claim --token "$token" >/dev/null
"$cli" release c2 --token "$token" >/dev/null
[[ $(cat c2/private) == tracked ]]
echo 'PASS conflicting ignored file survives fast-forward attempt'

old=$(head_of c2)
git -C seed switch -q --orphan rewrite
git -C seed commit -qm rewritten --allow-empty
git -C seed push -q --force origin HEAD:main
expect_error 4 claim_blocked claim c2 --task rewritten
jq -e '.error.details.reason=="base_ahead"' err >/dev/null
[[ $(head_of c2) == "$old" && $(git -C c2 rev-parse origin/main) == "$(head_of seed)" ]]
echo 'PASS newly diverged base stays unchanged and reserved after fetch'

git -C c3 remote set-url origin "$tmp/upstream.git"
git -C c3 remote rename origin team
git -C seed push -q origin HEAD:refs/heads/releases/next
git -C c3 fetch -q team
git -C c3 switch -qc releases/next --track team/releases/next
"$cli" repo add custom --remote team --base-branch releases/next >/dev/null
"$cli" checkout add custom c3 >/dev/null
"$cli" status --repo custom | jq -e '.[0].git.base_upstream=="refs/remotes/team/releases/next"' >/dev/null
token=$("$cli" claim auto --repo custom --task custom | jq -er .token)
"$cli" release c3 --token "$token" >/dev/null
echo 'PASS custom remote and nested base branch'

# Different authentication, same URL. Keep @ in the path and query in the
# digest. GIT_ALLOW_PROTOCOL=file also prevents contacting external servers.
"$cli" repo add identities >/dev/null
url='example.invalid/org/a@b?key=private-query#private-fragment'
for c in h1 h2; do
    git clone -q upstream.git "$c"
    git -C "$c" remote set-url origin "https://private-user-$c:private-pass@$url"
    "$cli" checkout add identities "$c" >>observed
done
expected=$(printf %s "https://$url" | sha256sum | cut -d' ' -f1)
[[ $(sql "SELECT remote_identity FROM repositories WHERE name='identities'") == "$expected" ]]
git -C h1 remote set-url origin "https://private-user:private-pass@$url-changed"
expect_error 2 remote_mismatch checkout add identities h1
cat err >>observed
expect_error 4 not_ready claim h1 --task changed
cat err >>observed
"$cli" status --repo identities >state
jq -e '.[0].note=="remote_changed" and .[0].lease==null and .[1].status=="free"' state >/dev/null
cat state >>observed
expect_error 4 claim_blocked claim h2 --task offline
cat err >>observed
"$cli" history --details >>observed
"$cli" repo list >>observed
sql .dump >>observed
if grep -Eq 'private-|example\.invalid|https://' observed; then fail "remote URL leaked"; fi
[[ $(sql 'PRAGMA integrity_check') == ok && -z $(sql 'PRAGMA foreign_key_check') ]]
echo 'PASS URL identity, changed remote and redaction on status, errors, history and storage'

"$cli" repo add colon >/dev/null
for d in left right; do
    mkdir "$d"
    repository "$d/seed"
    git clone -q --bare "$d/seed" "$d/remote:main.git"
    git clone -q "./$d/remote:main.git" "$d/room"
    git -C "$d/room" remote set-url origin ../remote:main.git
done
"$cli" checkout add colon left/room --name first >/dev/null
expect_error 2 remote_mismatch checkout add colon right/room --name second
git -C right/room remote set-url origin "$tmp/left/remote:main.git"
"$cli" checkout add colon right/room --name second >/dev/null
old=$(printf %s '../remote:main.git' | sha256sum | cut -d' ' -f1)
sql "UPDATE repositories SET remote_identity='$old' WHERE name='colon'"
expect_error 2 remote_mismatch checkout add colon left/room --name first
expect_error 4 not_ready claim first --task changed
jq -e '.error.details.reason=="remote_changed"' err >/dev/null
[[ $(sql "SELECT remote_identity FROM repositories WHERE name='colon'") == "$old" ]]
echo 'PASS local colon paths, equivalent remotes and unchanged ambiguous bindings'

"$cli" repo add scp >/dev/null
for name in one two; do
    git clone -q upstream.git "$name"
    git -C "$name" remote set-url origin git@example.invalid:project/repo.git
    "$cli" checkout add scp "$name" >/dev/null
done
echo 'PASS SCP-style remotes stay independent of the checkout path'

"$cli" repo add fallback >/dev/null
git clone -q --bare upstream.git offline.git
for room in earlier later; do
    git clone -q offline.git "$room"
    "$cli" checkout add fallback "$room" >/dev/null
done
prior=$(head_of later)
mv offline.git restored.git
expect_error 4 claim_blocked claim auto --repo fallback --task offline
jq -e '.error.details.reason=="fetch_failed" and .error.details.reservation.checkout=="earlier"' err >/dev/null
[[ $(sql "SELECT count(*) FROM events WHERE checkout='later'") == 0 ]]
[[ $(sql "SELECT count(*) FROM leases WHERE checkout='later'") == 0 && $(head_of later) == "$prior" ]]
mv restored.git offline.git
token=$(jq -er .error.details.reservation.token err)
"$cli" recover earlier --action claim --token "$token" >/dev/null
"$cli" release earlier --token "$token" >/dev/null
echo 'PASS a failed fetch retains the selected checkout and leaves later candidates untouched'
