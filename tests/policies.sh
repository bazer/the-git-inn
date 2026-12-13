#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed server.git
"$cli" init >/dev/null
mkdir shim
export REAL_GIT=$(command -v git) COUNT="$tmp/count"
cat >shim/git <<'SH'
#!/usr/bin/env bash
[[ ${3-} != fetch ]] || echo fetch >>"$COUNT"
exec "$REAL_GIT" "$@"
SH
chmod +x shim/git
export PATH="$tmp/shim:$PATH"
for policy in both on-claim none; do
    git clone -q server.git "$policy"
    "$cli" repo add "$policy" --sync "$policy" >/dev/null
    "$cli" checkout add "$policy" "$policy" >/dev/null
    : >count
    token=$("$cli" claim "$policy" --task test | jq -er .token)
    git -C "$policy" switch -qc task
    touch "$policy/dirty"
    expect_error 4 release_blocked release "$policy" --token "$token"
    jq -e '.error.details.reason=="dirty_checkout"' err >/dev/null
    rm "$policy/dirty"
    git -C seed commit -q --allow-empty -m advance
    git -C seed push -q "$tmp/server.git" main
    old=$(git -C "$policy" rev-parse HEAD)
    mv server.git offline
    if [[ $policy == both ]]; then
        expect_error 4 release_blocked recover both --action release --token "$token"
        jq -e '.error.details.reason=="fetch_failed"' err >/dev/null
        mv offline server.git
        "$cli" recover both --action release --token "$token" >/dev/null
        [[ $(wc -l <count) == 3 && $(git -C both rev-parse HEAD) == $(git -C seed rev-parse HEAD) ]]
        continue
    fi
    "$cli" recover "$policy" --action release --token "$token" | jq -e --arg old "$old" '.head==$old and .branch=="main"' >/dev/null
    if [[ $policy == none ]]; then
        token=$("$cli" claim none --task local | jq -er .token)
        "$cli" release none --token "$token" >/dev/null
        [[ ! -s count ]]
        mv offline server.git
        continue
    fi
    [[ $(wc -l <count) == 1 ]]
    expect_error 4 claim_blocked claim on-claim --task offline
    token=$(jq -er '.error.details.reservation.token' err)
    mv offline server.git
    "$cli" recover on-claim --action claim --token "$token" | jq -e '.pulled_at!=null' >/dev/null
    [[ $(git -C on-claim rev-parse HEAD) == $(git -C seed rev-parse HEAD) ]]
    git -C on-claim commit -q --allow-empty -m unpublished
    expect_error 4 release_blocked release on-claim --token "$token"
    jq -e '.error.details.reason=="base_ahead"' err >/dev/null
    "$cli" heartbeat on-claim --token "$token" | jq -e '.state=="blocked"' >/dev/null
    [[ $(wc -l <count) == 3 ]]
done
echo 'PASS sync policies, offline recovery, retained ownership and fetch counts'
