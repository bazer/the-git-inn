#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

other="$(dirname "$cli")/bin/git-inn"
if [[ $cli == */bin/git-inn ]]; then other="$(dirname "$cli")/../git-inn"; fi
if [[ -n ${INN_TEST_REFERENCE:-} ]]; then
    other=$INN_TEST_REFERENCE
    [[ -x $other ]]
fi
repository c1
"$cli" init >/dev/null
"$cli" repo add demo --sync none >/dev/null
"$cli" checkout add demo c1 >/dev/null
"$cli" doctor | jq -e '.healthy and (.issues|length)==0' >/dev/null
"$cli" status | jq -e '.[0].status=="free"' >/dev/null
"$cli" status --table | grep -q Checkout
"$cli" status --table --color always >colored
grep -q $'\033\\[32m' colored
expect_error 2 usage status --watch
expect_error 2 usage history --table
expect_error 2 usage history --before 0
expect_error 2 usage status --width 10
expect_error 2 usage history --interval 1
expect_error 2 usage status --color sometimes

# Include emoji and fullwidth letters when testing column widths.
# User-controlled strings must not move the cursor, even in detail output.
task=$'Read 👋 \uFF21\uFF22👩🏽‍💻\nline 2\033[2J\302\23331m'
token=$("$cli" claim c1 --task "$task" | jq -er .token)
"$cli" status --width 52 --color never >narrow
LC_ALL=C.UTF-8 awk 'length>52 {exit 1}' narrow
# One extra column makes the complete two-column emoji fit before the
# ellipsis. Never leave a partial cluster at the edge of the table.
grep -q 'Read 👋 ＡＢ…$' narrow
"$cli" status --width 53 --color never >wider
grep -q 'Read 👋 ＡＢ👩🏽‍💻…$' wider
"$cli" status --table --details --color never >detail
if grep -q -e "$token" -e $'\033' -e $'\302\233' detail; then fail "unsafe detail output"; fi
"$cli" status --json --color always | jq -e --arg task "$task" '.[0].lease.task==$task' >/dev/null
echo 'PASS table width, ANSI sanitization, explicit formats and redirected JSON'

touch 'c1/file π'
changes=$(git -C c1 -c core.quotePath=false status --porcelain=v1)
"$cli" status --details --json | jq -e --arg files "$changes" '.[0].git.changes==$files' >/dev/null
expect_error 4 release_blocked release c1 --token "$token"
rc=0
"$cli" doctor >report || rc=$?
[[ $rc == 4 ]]
jq -e '(.healthy|not) and (.issues[0]|contains("blocked"))' report >/dev/null
rm 'c1/file π'
"$cli" recover c1 --action release --token "$token" >/dev/null
cursor=$("$cli" history --limit 1 | jq -er '.[0].sequence')
"$cli" history --before "$cursor" --limit 1 | jq -e 'length==1 and .[0].event=="blocked"' >/dev/null
"$cli" history --before "$cursor" --details --limit 1 | jq -e '.[0].event=="release_started"' >/dev/null
"$cli" doctor | jq -e '.healthy' >/dev/null
echo 'PASS doctor, changed files, filtered history pagination and recovery'

for pattern in single multi; do
    task=$(python3 -c 'import sys; print(("x" * 24000 if sys.argv[1]=="single" else "row\n" * 6000) + "\x9bEND-OF-TASK")' "$pattern")
    token=$("$cli" claim c1 --task "$task" | jq -er .token)
    args=(status --table --details --width 100 --color never)
    "$cli" "${args[@]}" >long
    grep -q END-OF-TASK long
    ! grep -q $'\302\233' long || fail 'unsafe long detail output'
    if [[ -x "$other" ]]; then "$other" "${args[@]}" | cmp long -; fi
    "$cli" release c1 --token "$token" >/dev/null
done
echo 'PASS long single-line and multiline detail output'

# Git must not run even when a checkout has vanished. Keep an active lease
# alongside it to check the redacted projection, filtering and stale threshold.
repository c2
"$cli" repo add other --sync none >/dev/null
"$cli" checkout add other c2 >/dev/null
mv c2 hidden
token=$("$cli" claim c1 --task "Fast status" | jq -er .token)
sql "UPDATE leases SET updated_at=updated_at-120000 WHERE checkout='c1'"
mkdir probes
printf '%s\n' '#!/bin/sh' 'touch "$REPO_POOL/git-called"' 'exit 1' >probes/git
chmod +x probes/git
(
    export PATH="$tmp/probes:$PATH"
    "$cli" status --fast --stale-minutes 1 --json >fast
    jq -e 'map(.checkout)==["c1","c2"] and all(.[]; .git=={"readiness":"unchecked"})
        and .[0].status=="claimed" and .[0].stale and .[0].lease.task=="Fast status"
        and .[1].status=="unreserved" and .[1].lease==null and (.[1].stale|not)' fast >/dev/null
    "$cli" status --fast --repo demo --json | jq -e 'length==1 and (.[0].stale|not)' >/dev/null
    "$cli" status --fast --table --width 40 --stale-minutes 1 >compact
    grep -Fq 'Git unchecked' compact
    grep -Fq 'claimed*' compact
    "$cli" status --fast --table --details >details
    if grep -Fq "$token" fast compact details; then fail 'fast status exposed a token'; fi
    expect_error 2 usage status --fast --show-tokens
    expect_error 2 usage history --fast
    expect_error 2 repo_not_found status --fast --repo missing
    [[ ! -e "$REPO_POOL/git-called" ]] || fail 'fast status invoked Git'
)
"$cli" status --repo other --json | jq -e '.[0].status=="unavailable"' >/dev/null
expect_error 4 unavailable claim c2 --task "Missing room"
"$cli" release c1 --token "$token" >/dev/null
echo 'PASS reservation-only status, redaction, stale thresholds, missing rooms and no Git probes'
