#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed server.git
mkdir shim
export REAL_GIT=$(command -v git) COUNT="$tmp/count"
cat >shim/git <<'SH'
#!/usr/bin/env bash
[[ ${3-} != fetch ]] || echo fetch >>"$COUNT"
exec "$REAL_GIT" "$@"
SH
chmod +x shim/git
export PATH="$tmp/shim:$PATH"
for policy in both on-book none; do
    export CODEX_THREAD_ID="worker-$policy"
    git clone -q server.git "$policy"
    "$cli" --pool "$REPO_POOL" pool register "$policy" --repo "$policy" --sync "$policy" >/dev/null
    : >count
    "$cli" book test --repo "$policy" >/dev/null
    git -C "$policy" switch -qc task
    touch "$policy/dirty"
    expect_error 4 release_blocked leave
    jq -e '.error.details.reason=="dirty_checkout"' err >/dev/null
    rm "$policy/dirty"
    git -C seed commit -q --allow-empty -m advance
    git -C seed push -q "$tmp/server.git" main
    old=$(git -C "$policy" rev-parse HEAD)
    mv server.git offline
    if [[ $policy == both ]]; then
        expect_error 4 release_blocked retry
        jq -e '.error.details.reason=="fetch_failed"' err >/dev/null
        mv offline server.git
        "$cli" retry >/dev/null
        [[ $(wc -l <count) == 3 && $(git -C both rev-parse HEAD) == $(git -C seed rev-parse HEAD) ]]
        continue
    fi
    "$cli" retry | jq -e --arg old "$old" '.head==$old and .branch=="main"' >/dev/null
    if [[ $policy == none ]]; then
        "$cli" book local --repo none >/dev/null
        "$cli" leave >/dev/null
        [[ ! -s count ]]
        mv offline server.git
        continue
    fi
    [[ $(wc -l <count) == 1 ]]
    expect_error 4 claim_blocked book offline --repo on-book
    mv offline server.git
    "$cli" retry | jq -e '.pulled_at!=null' >/dev/null
    [[ $(git -C on-book rev-parse HEAD) == $(git -C seed rev-parse HEAD) ]]
    git -C on-book commit -q --allow-empty -m unpublished
    expect_error 4 release_blocked leave
    jq -e '.error.details.reason=="base_ahead"' err >/dev/null
    [[ $(sql "SELECT state FROM leases WHERE checkout='on-book'") == blocked ]]
    [[ $(wc -l <count) == 3 ]]
done
echo 'PASS sync policies, offline recovery, retained ownership and fetch counts'
