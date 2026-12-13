#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed origin.git
git clone -q "$tmp/origin.git" room
"$cli" init >/dev/null
"$cli" repo add demo >/dev/null
"$cli" checkout add demo room >/dev/null

check() {
    jq -e --argjson active "$1" --arg text "$2" '
        .error.details.checkout=="room" and .error.details.reservation_active==$active
        and (.error.details.next|contains($text)) and (.error.message|contains($text))' err >/dev/null
}

touch room/draft
expect_error 4 not_ready claim room --task "Dirty preflight"
check false 'Save your changes'
rm room/draft
mv room hidden
expect_error 4 unavailable claim room --task "Missing clone"
check false 'git inn doctor'
mv hidden room
echo 'PASS unavailable and dirty checkout advice without a reservation'

token=$("$cli" claim room --task "Keep files" | jq -er .token)
expect_error 3 not_owner release room --token wrong
check true 'original owner'
printf 'save me' >'room/draft file'
touch $'room/unsafe\033[2Jname'
expect_error 4 release_blocked release room --token "$token"
check true 'Save your changes'
jq -e '.error.details.reason=="dirty_checkout" and (.error.details.changes|contains("draft file"))
    and (.error.details.next|contains("--action release"))' err >/dev/null
if grep -Fq -e "$token" -e $'\033' err; then fail 'unsafe release error'; fi
touch "room/$token"
expect_error 4 release_blocked recover room --action release --token "$token"
if grep -Fq "$token" err; then fail 'credential in changed filenames'; fi
rm "room/$token" $'room/unsafe\033[2Jname'
git -C room switch -q -c work
git -C room add 'draft file'
git -C room commit -qm 'Keep draft'
"$cli" recover room --action release --token "$token" | jq -e '.status=="free"' >/dev/null
[[ $(git -C room show 'work:draft file') == 'save me' ]]
echo 'PASS ownership advice, redacted filenames, preservation and release recovery'

mv origin.git offline
expect_error 4 claim_blocked claim room --task "Offline"
check true 'Check remote access'
jq -e '.error.details.reason=="fetch_failed" and (.error.details.next|contains("--action claim"))' err >/dev/null
token=$(jq -er .error.details.reservation.token err)
mv offline origin.git
"$cli" recover room --action claim --token "$token" >/dev/null
"$cli" release room --token "$token" >/dev/null
"$cli" doctor | jq -e .healthy >/dev/null
echo 'PASS fetch failure, original claim response and successful recovery'
