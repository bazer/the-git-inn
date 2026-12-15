#!/usr/bin/env bash
# Offline release rehearsal. Use the published Linux x86-64 binary and a local package.
set -euo pipefail
baseline=$(realpath "${2:?pass a packaged candidate and the published 0.6.0 executable}")
version=$(cat VERSION)
revision=$(git rev-parse HEAD)
source "$(dirname "$0")/fixture.sh"
umask 077

digest=b5bedd67a5332ab8292b51d8d3b185c6dbecb0b43da6d00f72abea9b939a3889
printf '%s  %s\n' "$digest" "$baseline" | sha256sum --check --status ||
    fail 'Expected the original Linux x86-64 binary from the 0.6.0 release'

use_build() {
    install -Dm755 "$1" "$tmp/prefix/bin/git-inn"
    local details
    details=$(git inn --version --details)
    [[ $details == "git-inn $2"$'\n'"commit $3"$'\n'*$'\n'"schema 5" ]] ||
        fail 'Unexpected version, commit or schema'
}
use_baseline() {
    use_build "$baseline" 0.6.0 8df8a676449ebfc74f33255eef6abe6c70a87837
}
events() {
    git inn history --json --details --include-heartbeats | jq -cS 'sort_by(.sequence)'
}
check_booking() {
    [[ $(sql 'PRAGMA user_version; PRAGMA integrity_check; PRAGMA foreign_key_check') == $'5\nok' ]]
    git inn doctor --json | jq -e '.healthy' >/dev/null
    git inn resume --json | jq -e --slurpfile saved booking '
        .state=="claimed" and .reservation_id==$saved[0].reservation_id and
        .path==$saved[0].path and .branch=="keep-me"' >/dev/null
    [[ $(git -C "$room" rev-parse HEAD) == "$tip" ]]
}

export PATH="$tmp/prefix/bin:$PATH"
use_baseline
repository seed
git inn setup seed --repo demo --rooms 1 --sync on-claim >/dev/null
git inn book upgrade --json >booking
room=$(jq -er .path booking)
[[ $room == "$REPO_POOL/repo-0" ]]
git -C "$room" switch -qc keep-me
git -C "$room" commit --allow-empty -qm 'Keep unpublished work across upgrades'
tip=$(git -C "$room" rev-parse HEAD)
check_booking
events >before
jq -e 'length >= 3 and any(.event=="heartbeat")' before >/dev/null
cp -a -- "$REPO_POOL" backup

use_build "$cli" "$version" "$revision"
events | cmp before -
git inn pool | jq -e '.repositories | length==1 and .[0].name=="demo" and
    .[0].sync_mode=="on-book" and (.[0].rooms | length)==1' >/dev/null
check_booking
events >after
jq -e --slurpfile orig before 'length > ($orig[0]|length) and .[:($orig[0]|length)]==$orig[0]' after >/dev/null

# Rolling back the executable leaves the newer history in the live pool.
use_baseline
events | cmp after -
check_booking
git inn leave --json | jq -e '.status=="free"' >/dev/null
[[ $(git -C "$room" rev-parse refs/heads/keep-me) == "$tip" ]]

# Restore the entire stopped pool to its original path, keeping the newer copy separate.
mv -- "$REPO_POOL" upgraded
cp -a -- backup "$REPO_POOL"
events | cmp before -
check_booking
use_build "$cli" "$version" "$revision"
check_booking
git inn leave --json | jq -e '.status=="free"' >/dev/null
[[ $(git -C "$room" rev-parse refs/heads/keep-me) == "$tip" ]]
[[ $(sql 'SELECT count(*) FROM leases; SELECT count(*) FROM sessions') == $'0\n0' ]]
echo "PASS 0.6.0 to $version with active session, history, unpublished work, binary rollback and cold restore"
