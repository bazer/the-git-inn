#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git -C seed switch -qc feature/base
git clone -q --bare seed 'server one.git'
setup=(pool create 'server one.git' 3 --repo backend --base-branch feature/base --remote upstream)
for n in 0 -1 1001 1.5 999999999999999999; do
    expect_error 2 usage pool create seed "$n"
done
expect_error 2 usage pool create seed --sync on-claim
expect_error 2 usage pool create seed --sync ff-only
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
"$cli" "${setup[@]}" --json | jq -e '.healthy and .total==3 and (.added|length)==2 and .sync_mode=="on-book"' >/dev/null
"$cli" book test >/dev/null
touch "$REPO_POOL/repo-0/work"
"$cli" "${setup[@]}" --json | jq -e '.added==[] and (.paths|length)==3' >/dev/null
[[ -f $REPO_POOL/repo-0/work ]]
rm "$REPO_POOL/repo-0/work"
"$cli" leave >/dev/null
"$cli" doctor | jq -e .healthy >/dev/null
expect_error 2 remote_mismatch pool create seed "${setup[@]:3}"
expect_error 2 repo_exists "${setup[@]}" --sync both
expect_error 2 usage pool create https://user:synthetic-secret@example.invalid/private.git 1
if grep -q synthetic-secret err; then fail 'credential leaked'; fi
echo 'PASS setup, independent clones, non-default base, retry and occupied room'
git clone -q --bare seed local.git
(unset REPO_POOL; "$cli" pool create local.git --repo renamed --sync none) | jq -e '.repository=="renamed" and .sync_mode=="none" and .healthy' >/dev/null
[[ -d local/repo-0/.git ]]
echo 'PASS default destination and local-only setup'

# Creation binds the source even with sync disabled. Manual local-only
# registration leaves a configured remote optional for room lookup.
git clone -q -o upstream -b main local.git offline
"$cli" --pool "$tmp/offline-pool" pool register offline --repo backend --remote upstream --sync none >/dev/null
"$cli" --pool "$tmp/offline-pool" book offline >/dev/null
git -C offline remote remove upstream
[[ $("$cli" --pool "$tmp/offline-pool" room --path) == "$tmp/offline" ]]
"$cli" --pool "$tmp/offline-pool" leave >/dev/null
"$cli" --pool "$tmp/local" book bound >/dev/null
git -C local/repo-0 remote set-url origin "$tmp/server one.git"
expect_error 4 remote_changed --pool "$tmp/local" room
git -C local/repo-0 remote set-url origin "$tmp/local.git"
"$cli" --pool "$tmp/local" leave >/dev/null
echo 'PASS manual local-only rooms and source-bound rooms with sync disabled'

# First registration must not initialize a destination for a foreign clone.
git clone -q -b main local.git bound
marker=bound/.git/repo-pool-bend.db
register=(pool register bound --repo api --sync none)
"$cli" --pool "$tmp/one" "${register[@]}" >/dev/null
cp "$marker" original.db
expect_error 3 checkout_registered --pool "$tmp/two" "${register[@]}"
[[ ! -e two ]]
cmp original.db "$marker"

git clone -q -b main local.git interrupted
marker=interrupted/.git/repo-pool-bend.db
register=(pool register interrupted --repo api --sync none)
touch blocked-destination
expect_error 2 usage --pool "$tmp/blocked-destination" "${register[@]}"
[[ ! -e $marker ]]
ln -s "$tmp/missing.db" "$marker"
expect_error 2 usage --pool "$tmp/two" "${register[@]}"
[[ ! -e two && -L $marker && ! -e missing.db ]]
rm "$marker"
touch "$marker"
inode=$(stat -c %i "$marker")
expect_error 2 usage --pool "$tmp/blocked-destination" "${register[@]}"
[[ ! -s $marker ]]
"$cli" --pool "$tmp/two" "${register[@]}" >/dev/null
[[ $(stat -c %i "$marker") == "$inode" ]]
[[ $(sqlite3 "$marker" 'SELECT checkout FROM binding') == interrupted ]]
echo 'PASS first registration rejects foreign and symlink markers and reuses an empty marker'

# A new destination requires an explicit --pool. Failed validation and a
# conflicting marker must not leave new groups or change the old settings.
export REPO_POOL="$tmp/manual"
db="$REPO_POOL/.repo-pool-bend/pool.db"
git clone -q -b main local.git first
git clone -q -b main local.git second
git clone -q -b main 'server one.git' different
expect_error 2 pool_not_found pool register first --repo api
expect_error 2 repo_required --pool "$REPO_POOL" pool register first
expect_error 2 base_missing --pool "$REPO_POOL" pool register first --repo api --base-branch missing
[[ ! -e $REPO_POOL ]]
expect_error 2 remote_missing --pool "$REPO_POOL" pool register first --repo api --remote missing
[[ ! -e $REPO_POOL ]]
git -C first branch --unset-upstream main
expect_error 4 upstream_invalid --pool "$REPO_POOL" pool register first --repo api
git -C first branch -q --set-upstream-to origin/main main
[[ ! -e $REPO_POOL && ! -e first/.git/repo-pool-bend.db ]]
"$cli" --pool "$REPO_POOL" pool register first --repo api | jq -e '.name=="first" and .repository=="api"' >/dev/null
"$cli" pool register second --name alias >/dev/null
"$cli" pool register second --name alias >/dev/null
expect_error 2 repo_exists pool register second --name alias --sync both
expect_error 2 remote_mismatch pool register different
expect_error 2 base_missing pool register different --repo absent --base-branch missing
expect_error 2 remote_missing pool register different --repo absent --remote missing
git -C different branch --unset-upstream main
expect_error 4 upstream_invalid pool register different --repo absent
[[ ! -e different/.git/repo-pool-bend.db ]]
git -C different branch -q --set-upstream-to origin/main main
expect_error 3 checkout_registered pool register local/repo-0 --repo foreign
[[ $(sql 'SELECT count(*) FROM repositories') == 1 ]]
"$cli" pool register different --repo web >/dev/null
sql "INSERT INTO repositories(name,base_branch) VALUES('empty','main')"
mv second missing
"$cli" pool >inventory
jq -e --arg dir "$tmp/second" '
    (.repositories|map(.name))==["api","empty","web"] and
    (.repositories[0] | .sync_mode=="on-book" and .rooms==[{"name":"alias","path":$dir},{"name":"first","path":($dir|sub("second$";"first"))}]) and
    .repositories[1].rooms==[]' inventory >/dev/null
"$cli" book test --repo api >/dev/null
"$cli" pool --json | cmp inventory -
expect_error 2 repo_required pool set-sync none
jq -e '.error.message | contains("api, empty, web")' err >/dev/null
expect_error 2 repo_required pool register first
expect_error 2 repo_required pool expand to 3
"$cli" leave >/dev/null
mv missing second
echo 'PASS atomic registration, repository choices and stable inventory with missing rooms'

# Run the suggested commands outside both pools with a conflicting REPO_POOL.
target="$tmp/Éva's team"
for cmd in "create local.git" "expand to 2"; do
    read -ra args <<<"$cmd"
    "$cli" --pool "$target" pool "${args[@]}" --repo api >result
    jq -e --arg target "$target" '.root==$target and .sync_mode=="on-book"' result >/dev/null
    python3 - "$cli" "$target" <<'PY'
import json, shlex, subprocess, sys
args = shlex.split(json.load(open("result"))["next"])
assert args == ["git", "inn", "--pool", sys.argv[2], "book", "TASK", "--repo", "api"], args
booking = json.loads(subprocess.check_output([sys.argv[1], *args[2:]]))
assert booking["path"] == sys.argv[2] + "/repo-0"
PY
    "$cli" --pool "$target" leave >/dev/null
done
echo 'PASS quoted booking suggestions select the right pool and repository'

# A terminal gets readable inventory unless JSON was explicitly requested.
python3 - "$cli" <<'PY'
import json, os, pty, subprocess, sys
def terminal(*args):
    master, slave = pty.openpty()
    try:
        subprocess.run([sys.argv[1], "pool", *args], stdout=slave, check=True)
        return os.read(master, 4096).decode()
    finally:
        os.close(slave)
        os.close(master)
text = terminal()
assert "fetch on booking" in text and "No rooms" in text and "alias" in text, text
assert json.loads(terminal("--json")) == json.load(open("inventory"))
PY
echo 'PASS terminal inventory and explicit JSON'
