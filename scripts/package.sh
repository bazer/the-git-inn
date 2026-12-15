#!/usr/bin/env bash
# Package the tested binary. Publication belongs only to the release workflow.
set -euo pipefail
version=$(cat VERSION)
tag=${1:?expected a release tag}
revision=${2:?expected a commit}
compiler=$("$3" version)
sqlite=$(command -v sqlite3)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $tag == "v$version" ]] ||
    { echo "Tag $tag does not match VERSION ($version)" >&2; exit 1; }
[[ $(uname -sm) == 'Linux x86_64' && $revision == "$(git rev-parse HEAD)" ]] ||
    { echo 'Expected Linux x86-64 at the selected commit' >&2; exit 1; }

asset="git-inn-$tag-linux-x86_64"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
out="$PWD/bin/$tag"
install -Dm755 bin/git-inn "$tmp/dist/$asset"
(
    cd "$tmp/dist"
    sha256sum "$asset" >SHA256SUMS
    sha256sum --check SHA256SUMS
    install -Dm755 "$asset" "$tmp/prefix/bin/git-inn"
    cd "$tmp"
    unset REPO_POOL
    for variable in "${!GIT_@}"; do unset "$variable"; done
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file
    export PATH="$tmp/prefix/bin:/usr/bin:/bin"
    [[ $(command -v git-inn) == "$tmp/prefix/bin/git-inn" ]]
    short=$(git inn --version)
    [[ $short == "git-inn $version" ]]
    git init -q -b main seed
    git -C seed -c user.name=Pilot -c user.email=pilot@example.invalid commit -qm initial --allow-empty
    git clone -q --bare seed server.git
    git inn --pool "$tmp/trial" pool create "$tmp/server.git" --name packaged --json |
        jq -e '.healthy and .total==1 and .sync_mode=="on-book"' >/dev/null
    cd "$tmp/trial"
    git inn doctor --json | jq -e '.healthy' >/dev/null
    git inn status --json | jq -e 'length==1 and .[0].status=="free"' >/dev/null
    git inn book smoke --session package | jq -e '.state=="claimed"' >/dev/null
    git inn resume --session package | jq -e '.state=="claimed" and .branch=="main"' >/dev/null
    git inn leave --session package | jq -e '.status=="free"' >/dev/null
    cd "$tmp"
    schema=$("$sqlite" "$tmp/trial/.repo-pool-bend/pool.db" 'PRAGMA user_version')
    expected="git-inn $version
commit $revision
$compiler
schema $schema"
    git inn --version --details | tee dist/identity.txt
    [[ $(cat dist/identity.txt) == "$expected" ]] ||
        { echo 'Packaged build identity mismatch' >&2; exit 1; }
)
mkdir -p "$out"
cp "$tmp/dist/$asset" "$tmp/dist/SHA256SUMS" "$out/"
echo "Verified $out/$asset"
