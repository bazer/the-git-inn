#!/usr/bin/env bash
# Optional contract test. The two executables never share a pool or a clone.
set -euo pipefail
reference=$(realpath -e "${2:?Set REFERENCE_CLI to the path of the reference Repo Pool executable}")
source "$(dirname "$0")/fixture.sh"
unset REPO_POOL
export DOTNET_CLI_HOME="$tmp" DOTNET_CLI_TELEMETRY_OPTOUT=1
export REPO_POOL_OWNER=owner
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
    "$cli" --pool pool init --name contract --time-zone Europe/Madrid --json | jq -cS '{name,time_zone}'
    "$cli" --pool pool repo add backend --json | jq -cS '{name,base_branch,remote,sync_mode}'
    for name in c1 c2; do
        "$cli" --pool pool checkout add backend "$name" --json | jq -cS '{name,repository}'
    done
    (cd pool/sub && "$cli" repo list --json) | jq -cS 'map({name,base_branch,remote,sync_mode})'
    cd c2/src/sub
    "$cli" claim auto --prefer c2 --task 'Contract ✓' --json >"$root/lease"
    token=$(jq -er '.token | select(length>0)' "$root/lease")
    id=$(jq -er '.reservation_id | select(length>0)' "$root/lease")
    jq -e --arg dir "$root/c2" '.checkout=="c2" and .state=="claimed" and .path==$dir' "$root/lease" >/dev/null
    [[ $(git rev-parse HEAD) == $(git -C "$tmp/seed" rev-parse HEAD) ]]
    jq -cS '{checkout,state,owner,task}' "$root/lease"
    "$cli" status --json >"$root/status"
    ! grep -Fq -- "$token" "$root/status" || fail 'token in public status'
    jq -cS 'map({checkout,repository,status,branch:.git.branch,owner:.lease.owner})' "$root/status"
    expect_error 3 not_owner heartbeat c2 --token incorrect
    rm out err
    "$cli" heartbeat c2 --token "$token" --json >"$root/beat"
    jq -e --arg id "$id" '.reservation_id==$id' "$root/beat" >/dev/null
    jq -cS '{checkout,state,owner,task}' "$root/beat"
    touch work
    expect_error 4 release_blocked release c2 --token "$token"
    [[ -e work ]]
    rm out err work
    "$cli" status --json | jq -cS 'map({checkout,status,operation:.lease.operation})'
    "$cli" recover c2 --action release --token "$token" --json | jq -cS '{checkout,branch,status}'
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
