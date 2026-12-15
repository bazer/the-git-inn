#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"
# Optionally create the pool with the released executable.
old=${INN_TEST_060:-$cli}
repository seed
remote="$tmp/café 雪 🏡.git"
git clone -q --bare seed "$remote"
if [[ -n ${INN_TEST_060:-} ]]; then
    "$old" setup "$remote" --repo demo --rooms 1 >/dev/null
else
    "$cli" --pool "$REPO_POOL" pool create "$remote" --repo demo >/dev/null
fi
[[ $(sql "SELECT remote_identity FROM repositories WHERE name='demo'") == "$(printf %s "$remote" | sha256sum | cut -d' ' -f1)" ]]
export CODEX_THREAD_ID=$'café e\u0301 雪 🏡\nworker'
id=$("$old" book task --repo demo | jq -er .reservation_id)
key=$(printf %s "$CODEX_THREAD_ID" | sha256sum | cut -d' ' -f1)
lock="$REPO_POOL/.repo-pool-bend/session-$key.db"
inode=$(stat -c '%d:%i' "$lock")
"$cli" book task --repo demo | jq -e --arg id "$id" '.reservation_id==$id' >/dev/null
"$cli" resume | jq -e --arg id "$id" '.reservation_id==$id' >/dev/null
[[ $(stat -c '%d:%i' "$lock") == "$inode" ]]
[[ $(find "$REPO_POOL/.repo-pool-bend" -name 'session-*.db' | wc -l) == 1 ]]
"$cli" leave >/dev/null

# stat follows live links. Publication must still reject a dangling link.
ln -s missing "$REPO_POOL/repo-1"
expect_error 4 path_conflict pool expand to 2
[[ -L $REPO_POOL/repo-1 && ! -e $REPO_POOL/missing ]]
mkdir legacy
ln -s legacy root-link
ln -s input.json file-link
if [[ -n ${INN_TEST_060:-} ]]; then
    "$old" repo add archive --sync none >/dev/null
fi
echo '{"version":1,"leases":{}}' >input.json
expect_error 2 usage --pool "$REPO_POOL" pool import file-link --root root-link --repo archive
options=(--root legacy --repo archive)
# A four-byte scalar straddles the first block in the large document.
for size in 55 56 63 64 65 119 120 127 128 129 1048576; do
    python3 - "$size" >input.json <<'PY'
import sys
n = int(sys.argv[1])
prefix = b'{"version":1,"leases":{},"note":"'
body = prefix.ljust(63, b'x') + '🏡雪é'.encode() if n > 65 else prefix
sys.stdout.buffer.write(body.ljust(n - 4, b'x') + b'"}\r\n')
PY
    digest=$(sha256sum input.json | cut -d' ' -f1)
    "$cli" --pool "$REPO_POOL" pool import file-link "${options[@]}" |
        jq -e --arg hash "$digest" '.sha256==$hash and .dry_run' >/dev/null
done
if [[ -n ${INN_TEST_060:-} ]]; then
    "$old" import input.json "${options[@]}" --legacy-stopped >imported
else
    "$cli" --pool "$REPO_POOL" pool import input.json "${options[@]}" --legacy-stopped >imported
fi
jq -e '.already_imported==false' imported >/dev/null
"$cli" --pool "$REPO_POOL" pool import file-link "${options[@]}" --legacy-stopped |
    jq -e --arg hash "$digest" '.sha256==$hash and .already_imported' >/dev/null
[[ $(sql 'SELECT count(*) FROM imports') == 1 ]]
echo 'PASS stable lock, binding, remote and import digests across UTF-8 and SHA-256 boundaries'
