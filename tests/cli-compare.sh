#!/usr/bin/env bash
# Compare against an independently built 0.6.0 binary in the same fixture.
set -euo pipefail
baseline=$(realpath "${2:?pass a launcher and the reference executable}")
source "$(dirname "$0")/fixture.sh"

repository room
"$baseline" init >/dev/null
"$baseline" repo add demo --sync none >/dev/null
"$baseline" checkout add demo room >/dev/null

# Preview both policies before the shared room is booked.
"$baseline" repo --pool "$REPO_POOL" set-sync demo --dry-run none >reference.policy
"$cli" --pool "$REPO_POOL" pool set-sync none --repo demo --dry-run >actual.policy

capture() {
    local program=$1 output=$2 rc=0
    # Rejected input only. Neither executable may echo the synthetic value.
    "$program" book task --token=--synthetic=secret --json >out 2>"$output.err" || rc=$?
    [[ $rc == 2 && ! -s out ]] || fail 'expected usage error'
    jq -e '.error.code == "usage"' "$output.err" >/dev/null
    if grep -Fq synthetic "$output.err"; then fail 'credential in diagnostic'; fi

    # Idempotent booking keeps the generated ID and timestamps comparable.
    "$program" book task --repo demo --session explicit >"$output.json"
    jq -e '.owner=="explicit" and (has("token")|not)' "$output.json" >/dev/null
    PROGRAM="$program" script -qec '"$PROGRAM" book task --session explicit' /dev/null >"$output.tty"
    grep -Eq '(^| )room( |$)' "$output.tty"
    grep -Fxq "$tmp/room"$'\r' "$output.tty"
}
capture "$baseline" reference
capture "$cli" actual
for suffix in json policy; do cmp "reference.$suffix" "actual.$suffix"; done
echo 'PASS CLI parity with reference'
