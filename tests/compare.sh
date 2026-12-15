#!/usr/bin/env bash
# Optional contract test. The two executables never share a pool or a clone.
set -euo pipefail
reference=$(realpath -e "${2:?Set REFERENCE_CLI to the path of the reference Repo Pool executable}")
source "$(dirname "$0")/fixture.sh"
unset REPO_POOL
export DOTNET_CLI_HOME="$tmp" DOTNET_CLI_TELEMETRY_OPTOUT=1
export CODEX_THREAD_ID=owner
repository seed
git clone -q --bare seed server.git
for side in reference bend; do
    git clone -q "$tmp/server.git" "$side/c1"
    git clone -q "$tmp/server.git" "$side/c2"
done
# Both clients must fetch the new commit before they can hand out c2.
git -C seed commit -q --allow-empty -m next
git -C seed push -q "$tmp/server.git" main

# Compare the common public fields. Paths, credentials, timestamps and
# generated ids vary by run, so check their relationships within each pool.
exercise() (
    local cli=$1 root=$2 token id
    cd "$root"
    mkdir -p c2/src/sub pool/sub
    if [[ $cli == "$reference" ]]; then
        export REPO_POOL_OWNER=owner
        "$cli" --pool pool init --name pool --time-zone UTC --json | jq -cS '{name,time_zone}'
        "$cli" --pool pool repo add backend --json | jq -cS '{name,base_branch,remote,sync_mode}'
        for name in c1 c2; do
            "$cli" --pool pool checkout add backend "$name" --json | jq -cS '{name,repository}'
        done
        (cd pool/sub && "$cli" repo list --json) | jq -cS 'map({name,base_branch,remote,sync_mode})'
        cd c2/src/sub
        "$cli" claim auto --prefer c2 --task 'Contract ✓' --json >"$root/lease"
        token=$(jq -er '.token | select(length>0)' "$root/lease")
    else
        unset REPO_POOL_OWNER
        for name in c1 c2; do
            "$cli" --pool pool pool register "$name" --repo backend --sync both >"$root/$name.json"
        done
        (cd pool/sub && "$cli" pool --json) >inventory
        jq -cS '{name,time_zone}' inventory
        # The reference spells the policy for fetching on both operations ff-only.
        jq -e '.repositories | length==1 and .[0].sync_mode=="both" and
            (.[0].rooms | map(.name))==["c1","c2"]' inventory >/dev/null
        jq -cS '.repositories | map({name,base_branch,remote,sync_mode:"ff-only"})' inventory >repositories
        jq -cS '.[]' repositories
        jq -cS '{name,repository}' c1.json c2.json
        cat repositories
        # Make c2 the only ready room without a manual room selector.
        touch c1/work
        cd c2/src/sub
        "$cli" book 'Contract ✓' --repo backend --json >"$root/lease"
        rm "$root/c1/work"
        token=$(sqlite3 "$root/pool/.repo-pool-bend/pool.db" 'SELECT token FROM leases')
        [[ -n $token ]] && ! grep -Fq -- "$token" "$root/lease" || fail 'missing or exposed credential'
    fi
    id=$(jq -er '.reservation_id | select(length>0)' "$root/lease")
    jq -e --arg dir "$root/c2" '.checkout=="c2" and .state=="claimed" and .path==$dir' "$root/lease" >/dev/null
    [[ $(git rev-parse HEAD) == $(git -C "$tmp/seed" rev-parse HEAD) ]]
    jq -cS '{checkout,state,owner,task}' "$root/lease"
    "$cli" status --json >"$root/status"
    ! grep -Fq -- "$token" "$root/status" || fail 'token in public status'
    jq -cS 'map({checkout,repository,status,branch:.git.branch,owner:.lease.owner})' "$root/status"
    if [[ $cli == "$reference" ]]; then
        expect_error 3 not_owner heartbeat c2 --token incorrect
        "$cli" heartbeat c2 --token "$token" --json >"$root/beat"
    else
        expect_error 3 no_session resume --session other
        "$cli" resume --json >"$root/beat"
    fi
    rm out err
    jq -e --arg id "$id" '.reservation_id==$id' "$root/beat" >/dev/null
    jq -cS '{checkout,state,owner,task}' "$root/beat"
    touch work
    if [[ $cli == "$reference" ]]; then
        expect_error 4 release_blocked release c2 --token "$token"
    else
        expect_error 4 release_blocked leave
    fi
    [[ -e work ]]
    rm out err work
    "$cli" status --json | jq -cS 'map({checkout,status,operation:.lease.operation})'
    if [[ $cli == "$reference" ]]; then
        "$cli" recover c2 --action release --token "$token" --json
    else
        "$cli" retry --json
    fi | jq -cS '{checkout,branch,status}'
    "$cli" history --details --include-heartbeats --json >"$root/history"
    ! grep -Fq -- "$token" "$root/history" || fail 'token in public history'
    jq -e --arg id "$id" 'length>0 and all(.[]; .reservation_id==$id)' "$root/history" >/dev/null
    jq -cS 'map({sequence,event,repository,checkout,owner,task})' "$root/history"
    "$cli" history c2 --before 7 --limit 2 --owner owner --json | jq -cS 'map({sequence,event})'
    "$cli" doctor --json | jq -cS '{healthy,issues}'
)

exercise "$reference" "$tmp/reference" >expected
exercise "$cli" "$tmp/bend" >actual
diff -u expected actual
echo 'PASS reference CLI and The Git Inn agree on discovery, fast-forward, leases, recovery and filtered history'
