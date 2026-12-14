#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed server.git
git clone -q server.git c1
git clone -q server.git c2
"$cli" init >/dev/null
"$cli" repo add backend >/dev/null
"$cli" checkout add backend c1 >/dev/null
"$cli" checkout add backend c2 >/dev/null
old=$(git -C c1 rev-parse HEAD)
git -C seed commit -qm upstream --allow-empty
git -C seed push -q "$tmp/server.git" main
new=$(git -C seed rev-parse HEAD)

# Pause the local server while c1 holds its checkout lock. A new file
# created during fetch must block the fast-forward before HEAD moves.
export BARRIER="$tmp" PATH="$tmp:$PATH"
cat >paused-upload-pack <<'SH'
#!/bin/sh
touch "$BARRIER/ready"
for i in $(seq 1 400); do
    if [ -e "$BARRIER/go" ]; then exec git-upload-pack "$@"; fi
    sleep 0.05
done
exit 1
SH
chmod +x paused-upload-pack
git -C c1 config remote.origin.uploadpack paused-upload-pack
"$cli" claim c1 --task paused >pending 2>error &
pid=$!
for i in {1..300}; do
    if [[ -f ready ]]; then break; fi
    sleep 0.05
done
[[ -f ready ]] || fail "fetch never started"
[[ $(sql "SELECT state FROM leases WHERE checkout='c1'") == claiming ]]
# Start both contenders together so two source compilations do not run
# serially inside the paused Git operation's timeout.
expect_error 3 busy claim c1 --task locked &
locked=$!
other=$("$cli" claim auto --task concurrent | jq -er 'select(.checkout=="c2") | .token')
wait "$locked"
[[ $(git -C c2 rev-parse HEAD) == "$new" ]]
echo preserve >c1/untracked
touch go
rc=0
wait "$pid" || rc=$?
[[ $rc == 4 && ! -s pending && $(cat c1/untracked) == preserve ]]
token=$(jq -er 'select(.error.details.reason=="dirty_checkout") | .error.details.reservation.token' error)
[[ $(git -C c1 rev-parse origin/main) == "$new" && $(git -C c1 rev-parse HEAD) == "$old" ]]
mv c1/untracked saved
git -C c1 config --unset remote.origin.uploadpack
"$cli" recover c1 --token "$token" --action claim >/dev/null
[[ $(git -C c1 rev-parse HEAD) == "$new" ]]
"$cli" release c1 --token "$token" >/dev/null
"$cli" release c2 --token "$other" >/dev/null
echo 'PASS independent progress during fetch and recheck before fast-forward'
