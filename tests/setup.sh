#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git -C seed switch -qc feature/base
git clone -q --bare seed 'server one.git'
setup=(setup 'server one.git' --repo backend --base-branch feature/base --remote upstream --rooms 3)
for n in 0 -1 1.5 999999999999999999; do
    expect_error 2 usage setup seed --rooms "$n"
done
[[ ! -e $REPO_POOL ]]
mkdir shim
export REAL_GIT=$(command -v git)
cat >shim/git <<'SH'
#!/usr/bin/env bash
if [[ ${3-} == clone && -d $REPO_POOL/repo-0 ]]; then
    echo synthetic-secret >&2
    exit 1
fi
exec "$REAL_GIT" "$@"
SH
chmod +x shim/git
PATH="$tmp/shim:$PATH" expect_error 4 clone_failed "${setup[@]}"
if grep -q synthetic-secret err; then fail 'credential leaked'; fi
[[ $(sql 'SELECT count(*) FROM checkouts') == 1 ]]
"$cli" "${setup[@]}" --json | jq -e '.healthy and .total==3 and (.added|length)==2 and .sync_mode=="on-claim"' >/dev/null
token=$("$cli" claim auto --task test | jq -er .token)
touch "$REPO_POOL/repo-0/work"
"$cli" "${setup[@]}" --json | jq -e '.added==[] and (.paths|length)==3' >/dev/null
[[ -f $REPO_POOL/repo-0/work ]]
rm "$REPO_POOL/repo-0/work"
"$cli" release repo-0 --token "$token" >/dev/null
"$cli" doctor | jq -e .healthy >/dev/null
expect_error 2 remote_mismatch setup seed "${setup[@]:2}"
expect_error 2 repo_exists "${setup[@]}" --sync both
expect_error 2 usage setup https://user:synthetic-secret@example.invalid/private.git --rooms 1
if grep -q synthetic-secret err; then fail 'credential leaked'; fi
echo 'PASS setup, independent clones, non-default base, retry and occupied room'
git clone -q --bare seed local.git
(unset REPO_POOL; "$cli" setup local.git --rooms 1 --sync none) | jq -e '.repository=="local" and .sync_mode=="none" and .healthy' >/dev/null
[[ -d local/repo-0/.git ]]
echo 'PASS default destination and local-only setup'
