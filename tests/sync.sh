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
register_room c1 --repo backend --sync both
register_room c1 --repo backend --sync both
expect_error 2 repo_exists pool register c1 --repo backend --sync none
expect_error 2 repo_exists pool register c1 --repo backend --remote other
expect_error 2 usage pool register c1 --repo broken --remote -f
repository plain
expect_error 2 remote_missing pool register plain --repo backend
git -C c2 remote set-url origin ../upstream.git
register_room c2
git -C c3 remote set-url origin "$tmp/other.git"
expect_error 2 remote_mismatch pool register c3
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
"$cli" book first >claim
jq -e '.checkout=="c1" and .pulled_at!=null' claim >/dev/null
[[ $(head_of c1) == "$new" && $(cat c1/news) == first ]]
if git -C c1 show-ref --verify --quiet refs/heads/dont-touch; then fail "unexpected fetch mapping"; fi
git -C c1 switch -qc feature
git -C c1 commit -qm saved --allow-empty
saved=$(head_of c1)
advance second
git -C c1 config branch.main.merge refs/heads/another
expect_error 4 release_blocked leave
jq -e '.error.details.reason=="upstream_invalid"' err >/dev/null
[[ $(git -C c1 branch --show-current) == feature ]]
git -C c1 config branch.main.merge refs/heads/main
"$cli" retry | jq -e --arg head "$(head_of seed)" '.head==$head and .status=="free"' >/dev/null
[[ $(head_of c1) == "$(head_of seed)" && $(git -C c1 rev-parse feature) == "$saved" ]]
"$cli" history c1 | jq -e --arg first "$new" '.[2].head==$first and .[1].error=="upstream_invalid" and .[0].event=="released"' >/dev/null
echo 'PASS local status, explicit fetch, fast-forward on claim and release, preserved feature'

# The old tracking ref is still present when the server drops its branch.
git -C upstream.git update-ref -d refs/heads/main
expect_error 4 claim_blocked book vanished
id=$(jq -er '.error.details.reservation.reservation_id' err)
expect_error 4 session_pending resume
jq -e '.error.details.reservation | .error=="fetch_failed" and .state=="blocked"' err >/dev/null
"$cli" status | jq -e '.[0].lease.error=="fetch_failed" and .[1].status=="free"' >/dev/null
git -C seed push -q origin main
"$cli" retry | jq -e --arg id "$id" '.reservation_id==$id and .state=="claimed" and .error==null' >/dev/null
git -C c1 config remote.origin.uploadpack /nonexistent/git-inn-test
expect_error 4 release_blocked leave
jq -e '.error.details.reason=="fetch_failed"' err >/dev/null
git -C c1 config --unset remote.origin.uploadpack
"$cli" retry >/dev/null
echo 'PASS missing upstream, failed release and recovery with the original credentials'

git -C c1 config branch.main.remote other
"$cli" status | jq -e '.[0].note=="upstream_invalid" and .[0].lease==null' >/dev/null
git -C c1 config branch.main.remote origin
git -C c1 config --replace-all remote.origin.fetch '+refs/heads/*:refs/remotes/elsewhere/*'
"$cli" status | jq -e '.[0].note=="upstream_invalid" and .[0].lease==null' >/dev/null
git -C c1 config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
git -C c1 commit -qm unpublished --allow-empty
local_tip=$(head_of c1)
"$cli" status | jq -e '.[0].note=="base_ahead" and .[0].git.ahead==1 and .[0].lease==null' >/dev/null
"$cli" book fallback | jq -e '.checkout=="c2"' >/dev/null
"$cli" leave >/dev/null
[[ $(head_of c1) == "$local_tip" ]]
echo 'PASS upstream mapping, unpublished base commits and auto fallback'

# Git status is clean, but the upstream revision tracks an ignored file.
echo private >c2/.git/info/exclude
echo mine >c2/private
echo tracked >seed/private
git -C seed add private
advance collision
old=$(head_of c2)
expect_error 4 claim_blocked book ignored
jq -e '.error.details.reservation.checkout=="c2"' err >/dev/null
[[ $(head_of c2) == "$old" && $(cat c2/private) == mine ]]
mv c2/private saved
"$cli" retry >/dev/null
"$cli" leave >/dev/null
[[ $(cat c2/private) == tracked ]]
echo 'PASS conflicting ignored file survives fast-forward attempt'

old=$(head_of c2)
git -C seed switch -q --orphan rewrite
git -C seed commit -qm rewritten --allow-empty
git -C seed push -q --force origin HEAD:main
expect_error 4 claim_blocked book rewritten --session rewritten
jq -e '.error.details.reason=="base_ahead"' err >/dev/null
[[ $(head_of c2) == "$old" && $(git -C c2 rev-parse origin/main) == "$(head_of seed)" ]]
echo 'PASS newly diverged base stays unchanged and reserved after fetch'

git -C c3 remote set-url origin "$tmp/upstream.git"
git -C c3 remote rename origin team
git -C seed push -q origin HEAD:refs/heads/releases/next
git -C c3 fetch -q team
git -C c3 switch -qc releases/next --track team/releases/next
register_room c3 --repo custom --remote team --base-branch releases/next
"$cli" status --repo custom | jq -e '.[0].git.base_upstream=="refs/remotes/team/releases/next"' >/dev/null
"$cli" book custom --repo custom >/dev/null
"$cli" leave >/dev/null
echo 'PASS custom remote and nested base branch'

# Different authentication, same URL. Keep @ in the path and query in the
# digest. GIT_ALLOW_PROTOCOL=file also prevents contacting external servers.
url='example.invalid/org/a@b?key=private-query#private-fragment'
for c in h1 h2; do
    git clone -q upstream.git "$c"
    git -C "$c" remote set-url origin "https://private-user-$c:private-pass@$url"
    "$cli" --pool "$REPO_POOL" pool register "$c" --repo identities >>observed
done
expected=$(printf %s "https://$url" | sha256sum | cut -d' ' -f1)
[[ $(sql "SELECT remote_identity FROM repositories WHERE name='identities'") == "$expected" ]]
git -C h1 remote set-url origin "https://private-user:private-pass@$url-changed"
expect_error 2 remote_mismatch pool register h1 --repo identities
cat err >>observed
"$cli" status --repo identities >state
jq -e '.[0].note=="remote_changed" and .[0].lease==null and .[1].status=="free"' state >/dev/null
cat state >>observed
expect_error 4 claim_blocked book offline --repo identities --session identities
jq -e '.error.details.reservation.checkout=="h2"' err >/dev/null
cat err >>observed
"$cli" history --details >>observed
"$cli" pool >>observed
sql .dump >>observed
if grep -Eq 'private-|example\.invalid|https://' observed; then fail "remote URL leaked"; fi
[[ $(sql 'PRAGMA integrity_check') == ok && -z $(sql 'PRAGMA foreign_key_check') ]]
echo 'PASS URL identity, changed remote and redaction on status, errors, history and storage'

for d in left right; do
    mkdir "$d"
    repository "$d/seed"
    git clone -q --bare "$d/seed" "$d/remote:main.git"
    git clone -q "./$d/remote:main.git" "$d/room"
    git -C "$d/room" remote set-url origin ../remote:main.git
done
register_room left/room --repo colon --name first
expect_error 2 remote_mismatch pool register right/room --repo colon --name second
git -C right/room remote set-url origin "$tmp/left/remote:main.git"
register_room right/room --repo colon --name second
old=$(printf %s '../remote:main.git' | sha256sum | cut -d' ' -f1)
sql "UPDATE repositories SET remote_identity='$old' WHERE name='colon'"
expect_error 2 remote_mismatch pool register left/room --repo colon --name first
expect_error 3 no_checkout book changed --repo colon
"$cli" status --repo colon | jq -e 'length==2 and all(.[]; .note=="remote_changed" and .lease==null)' >/dev/null
[[ $(sql "SELECT remote_identity FROM repositories WHERE name='colon'") == "$old" ]]
echo 'PASS local colon paths, equivalent remotes and unchanged ambiguous bindings'

for name in one two; do
    git clone -q upstream.git "$name"
    git -C "$name" remote set-url origin git@example.invalid:project/repo.git
    register_room "$name" --repo scp
done
echo 'PASS SCP-style remotes stay independent of the checkout path'

git clone -q --bare upstream.git offline.git
for room in earlier later; do
    git clone -q offline.git "$room"
    register_room "$room" --repo fallback
done
prior=$(head_of later)
mv offline.git restored.git
expect_error 4 claim_blocked book offline --repo fallback
jq -e '.error.details.reason=="fetch_failed" and .error.details.reservation.checkout=="earlier"' err >/dev/null
[[ $(sql "SELECT count(*) FROM events WHERE checkout='later'") == 0 ]]
[[ $(sql "SELECT count(*) FROM leases WHERE checkout='later'") == 0 && $(head_of later) == "$prior" ]]
mv restored.git offline.git
"$cli" retry >/dev/null
"$cli" leave >/dev/null
echo 'PASS a failed fetch retains the selected checkout and leaves later candidates untouched'
