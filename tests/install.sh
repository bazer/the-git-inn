#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
make --no-print-directory -n -o bin/identity -W src/domain/phase.bend build >"$tmp/rebuild"
grep -q 'bash scripts/native.sh' "$tmp/rebuild"
make --no-print-directory install DESTDIR="$tmp/stage" PREFIX="/test path"
executable="$tmp/stage/test path/bin/git-inn"
cmp bin/git-inn "$executable"
release=$(cat VERSION)
expected="$(cat bin/identity)
schema 5"
short=$(bin/git-inn --version)
details=$(bin/git-inn --version --details)
[[ $short == "git-inn $release" && $details == "$expected" ]]
cd "$tmp"
for variable in "${!GIT_@}"; do unset "$variable"; done
export PATH="$tmp/stage/test path/bin:/usr/bin:/bin"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset REPO_POOL
git init -q -b main
git -c user.name=Tester -c user.email=test@example.invalid commit -qm unrelated --allow-empty
export GIT_INN_BUILD=unrelated
[[ $(command -v git-inn) == "$executable" ]]
installed=$(git-inn --version)
via_git=$(git inn --version)
details=$(git inn --version --details)
[[ $installed == "$short" && $via_git == "$short" && $details == "$expected" ]]
direct_help=$(git-inn --help)
via_git_help=$(git inn -h)
[[ -n $direct_help && $via_git_help == "$direct_help" ]]
git clone -q --bare . server.git
git inn --pool "$tmp/pool" pool create "$tmp/server.git" --name installed --time-zone Europe/Madrid >/dev/null
mkdir pool/sub
(cd pool/sub && git inn pool) | jq -e --arg root "$tmp/pool" '
    .name=="installed" and .root==$root and .time_zone=="Europe/Madrid" and
    (.repositories | length)==1 and (.repositories[0].rooms | length)==1' >/dev/null
(cd pool/sub && git inn doctor --json) | jq -e '.healthy' >/dev/null
echo 'PASS staged installation, standalone CLI and git inn outside the project'
