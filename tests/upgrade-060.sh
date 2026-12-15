#!/usr/bin/env bash
# Offline release rehearsal. Use the published Linux x86-64 binary and a local package.
set -euo pipefail
baseline=$(realpath "${2:?pass a packaged candidate and the published executable}")
version=$(cat VERSION)
revision=$(git rev-parse HEAD)
source "$(dirname "$0")/fixture.sh"
umask 077

old=${3:-0.6.0}
case "$old" in
    0.6.0)
        old_revision=8df8a676449ebfc74f33255eef6abe6c70a87837
        policy=on-claim
        current_policy=on-book
        digest=b5bedd67a5332ab8292b51d8d3b185c6dbecb0b43da6d00f72abea9b939a3889
        ;;
    0.7.0)
        old_revision=e781cd514b4173b5385721e49a9aeda64e7b2c79
        policy=both
        current_policy=both
        digest=87e1086b8bdf705d15bb158a6562e52447b7efd47d060c93a8cdb11a2246e495
        ;;
    *) fail "Unsupported baseline $old" ;;
esac
printf '%s  %s\n' "$digest" "$baseline" | sha256sum --check --status ||
    fail "Expected the original Linux x86-64 binary from the $old release"

use_build() {
    install -Dm755 "$1" "$tmp/prefix/bin/git-inn"
    local details
    details=$(git inn --version --details)
    [[ $details == "git-inn $2"$'\n'"commit $3"$'\n'*$'\n'"schema 5" ]] ||
        fail 'Unexpected version, commit or schema'
}
use_baseline() {
    use_build "$baseline" "$old" "$old_revision"
}
events() {
    git inn history --json --details --include-heartbeats --limit 0 | jq -cS 'sort_by(.sequence)'
}
check_booking() {
    if [[ $1 == baseline ]]; then
        git inn repo list | jq -e --arg mode "$policy" '
            length==1 and .[0].name=="demo" and .[0].sync_mode==$mode' >/dev/null
    else
        git inn pool | jq -e --arg mode "$current_policy" '
            .repositories | length==1 and .[0].name=="demo" and
            .[0].sync_mode==$mode and (.[0].rooms | length)==1' >/dev/null
    fi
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
git inn setup seed --repo demo --rooms 1 --sync "$policy" >/dev/null
git inn book upgrade --json >booking
room=$(jq -er .path booking)
[[ $room == "$REPO_POOL/repo-0" ]]
git -C "$room" switch -qc keep-me
git -C "$room" commit --allow-empty -qm 'Keep unpublished work across upgrades'
tip=$(git -C "$room" rev-parse HEAD)
check_booking baseline
events >before
jq -e 'length >= 3 and any(.event=="heartbeat")' before >/dev/null
cp -a -- "$REPO_POOL" backup

use_build "$cli" "$version" "$revision"
events | cmp before -
check_booking candidate
events >after
jq -e --slurpfile orig before 'length > ($orig[0]|length) and .[:($orig[0]|length)]==$orig[0]' after >/dev/null

# Rolling back the executable leaves the newer history in the live pool.
use_baseline
events | cmp after -
check_booking baseline
git inn leave --json | jq -e '.status=="free"' >/dev/null
[[ $(git -C "$room" rev-parse refs/heads/keep-me) == "$tip" ]]

# Restore the entire stopped pool to its original path, keeping the newer copy separate.
mv -- "$REPO_POOL" upgraded
cp -a -- backup "$REPO_POOL"
events | cmp before -
check_booking baseline
events >restored
use_build "$cli" "$version" "$revision"
events | cmp restored -
check_booking candidate
git inn leave --json | jq -e '.status=="free"' >/dev/null
[[ $(git -C "$room" rev-parse refs/heads/keep-me) == "$tip" ]]
[[ $(sql 'SELECT count(*) FROM leases; SELECT count(*) FROM sessions') == $'0\n0' ]]
echo "PASS $old to $version with active session, history, unpublished work, binary rollback and cold restore"
