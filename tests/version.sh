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
    [[ $("$1" --version) == "git-inn $release" ]]
    [[ $("$1" --version --details) == "$expected" ]]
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
if [[ ${2:-} == ci ]]; then
    # Two real source launchers plus the archive build. The native job
    # checks the checkout binary before staging it.
    check "$root/git-inn" "$revision" & checkout_pid=$!
    check ./git-inn unknown & source_pid=$!
    archive & archive_pid=$!
    result=0
    for pid in "$checkout_pid" "$source_pid" "$archive_pid"; do
        wait "$pid" || result=1
    done
    (( result == 0 ))
else
    check "$root/git-inn" "$revision"
    check "$root/bin/git-inn" "$revision"
    check ./git-inn unknown
    archive
fi
echo 'PASS source and native identities in checkout and archive'
