#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
make --no-print-directory -n -W src/domain/phase.bend build >"$tmp/rebuild"
grep -Fq 'src/main.bend -o bin/git-inn' "$tmp/rebuild"
make --no-print-directory install DESTDIR="$tmp/stage" PREFIX="/test path"
executable="$tmp/stage/test path/bin/git-inn"
cmp bin/git-inn "$executable"
cd "$tmp"
for variable in "${!GIT_@}"; do unset "$variable"; done
export PATH="$tmp/stage/test path/bin:/usr/bin:/bin"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset REPO_POOL
[[ $(command -v git-inn) == "$executable" ]]
[[ $(git-inn --version) == 'git-inn 0.5.0' ]]
[[ $(git inn --version) == "$(git-inn --version)" ]]
[[ $(git inn -h) == "$(git-inn --help)" ]]
git inn init --name installed >/dev/null
mkdir sub
(cd sub && git inn doctor --json) | jq -e '.healthy' >/dev/null
echo 'PASS staged installation, standalone CLI and git inn outside the project'
