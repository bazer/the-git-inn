#!/usr/bin/env bash
# Opt-in network check of published Linux assets. Run from a clone with release tags.
set -euo pipefail
if (( $# < 1 || $# > 2 )); then
    echo 'Usage: bash tests/mise.sh OLD_VERSION [NEW_VERSION]' >&2
    exit 2
fi
for version in "$@"; do
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
    git rev-parse --verify "refs/tags/v$version^{commit}" >/dev/null
done
[[ $# == 1 || $1 != "$2" ]] || exit 2
[[ $(uname -sm) == 'Linux x86_64' ]]
root=$(git rev-parse --show-toplevel)
mise=$(type -P mise) || { echo 'Install mise to check published binaries.' >&2; exit 1; }
mise=$(realpath "$mise")
tmp=$(realpath "$(mktemp -d)")
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
# Drop inherited pool, Git, XDG and mise settings before writing any global config.
env -i HOME="$PWD" PATH=/usr/bin:/bin LANG=C.UTF-8 GIT_CONFIG_NOSYSTEM=1 \
    bash -s -- "$root" "$mise" "$@" <<'CHECK'
set -euo pipefail
root=$1 mise=$2 old=$3
tool=github:bazer/the-git-inn
"$mise" --version

select_version() {
    "$mise" use -g "${tool}[bin=git-inn]@$1"
}

verify() {
    local tag="v$1" asset="git-inn-v$1-linux-x86_64" revision path digest details
    revision=$(git -C "$root" rev-parse --verify "refs/tags/$tag^{commit}")
    path=$(realpath "$("$mise" which git-inn)")
    [[ $path == "$HOME/"*/git-inn && -x $path ]]
    curl -fsSL --proto '=https' --max-time 60 \
        "https://github.com/bazer/the-git-inn/releases/download/$tag/SHA256SUMS" -o SHA256SUMS
    digest=$(awk -v file="$asset" '$2 == file && NF == 2 {print $1}' SHA256SUMS)
    [[ $digest =~ ^[a-f0-9]{64}$ ]]
    printf '%s  %s\n' "$digest" "$path" | sha256sum --check
    details=$("$path" --version --details)
    [[ $details == "git-inn $1"$'\n'"commit $revision"$'\n'* ]]
    [[ $("$mise" exec -- git-inn --version --details) == "$details" ]]
    [[ $("$mise" exec -- git inn --version --details) == "$details" ]]
    "$mise" exec -- git inn -h >/dev/null
    printf 'PASS %s %s SHA-256 %s\n' "$tag" "$revision" "$digest"
}

select_version "$old"
verify "$old"
if (( $# == 4 )); then
    previous=$("$mise" which git-inn)
    "$mise" upgrade --global --bump --no-prune "$tool@$4"
    verify "$4"
    [[ -x $previous ]]
    select_version "$old"
    verify "$old"
fi
CHECK
