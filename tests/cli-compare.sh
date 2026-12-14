#!/usr/bin/env bash
# Compare against an independently built 0.6.0 binary in the same fixture.
set -euo pipefail
baseline=$(realpath "${2:?pass a launcher and the reference executable}")
source "$(dirname "$0")/fixture.sh"

repository room
"$baseline" init >/dev/null
"$baseline" repo add demo --sync none >/dev/null
"$baseline" checkout add demo room >/dev/null

capture() {
    local program=$1 output=$2 rc=0
    "$program" book task --token=--synthetic=secret >out 2>"$output.err" || rc=$?
    [[ $rc == 2 && ! -s out ]] || fail 'expected usage error'
    jq -e '.error.code == "usage"' "$output.err" >/dev/null
    if grep -Fq synthetic "$output.err"; then fail 'credential in diagnostic'; fi

    # Idempotent booking keeps the generated ID and timestamps comparable.
    "$program" --session explicit book --repo demo task >"$output.json"
    jq -e '.owner=="explicit" and (has("token")|not)' "$output.json" >/dev/null
    PROGRAM="$program" script -qec '"$PROGRAM" book task --session explicit' /dev/null >"$output.tty"
    grep -q '^Booked room (claimed)' "$output.tty"
    "$program" repo --pool "$REPO_POOL" set-sync demo --dry-run none >"$output.policy"
}
capture "$baseline" reference
capture "$cli" actual
for suffix in err json tty policy; do cmp "reference.$suffix" "actual.$suffix"; done
echo 'PASS CLI parity with reference'
