#!/bin/bash
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
root=$PWD
release=$(cat VERSION)
compiler=$("$1" version)
revision=$(git rev-parse HEAD)
check() {
    local expected="git-inn $release
commit $2
$compiler
schema 5"
    local short details
    short=$("$1" --version)
    details=$("$1" --version --details)
    [[ $short == "git-inn $release" && $details == "$expected" ]]
}
# Put the archive below an unrelated repository to catch parent discovery.
git init -q -b main "$tmp"
git -C "$tmp" -c user.name=Tester -c user.email=test@example.invalid commit -qm unrelated --allow-empty
mkdir "$tmp/archive"
git ls-files -z | tar --null -T - -cf - | tar -C "$tmp/archive" -xf -
if [[ -d .tools ]]; then ln -s "$root/.tools" "$tmp/archive/.tools"; fi
cd "$tmp/archive"
archive() {
    make --no-print-directory build
    check ./bin/git-inn unknown
}
if [[ ${2:-} == source ]]; then
    # Keep one real, uncached Bend invocation independent of both JS launchers.
    "$1" src/main.bend -- --help >direct
    "$root/git-inn" --help | cmp direct -
    check "$root/git-inn" "$revision"
    check ./git-inn unknown
    echo 'PASS source identities in checkout and archive'
elif [[ ${2:-} == archive ]]; then
    archive
    echo 'PASS native archive identity'
else
    check "$root/git-inn" "$revision"
    check "$root/bin/git-inn" "$revision"
    check ./git-inn unknown
    archive
    echo 'PASS source and native identities in checkout and archive'
fi
