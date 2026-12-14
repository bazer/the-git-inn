#!/usr/bin/env bash
# Measure the runtime package closure. Run from the repository root on Linux.
set -euo pipefail
ref=$(git rev-parse --verify --end-of-options "${1:-HEAD}^{commit}")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tmp=$(realpath "$tmp")
mkdir "$tmp/src" "$tmp/home"
git archive "$ref" | tar -xf - -C "$tmp/src"
if [[ -d .tools ]]; then ln -s "$PWD/.tools" "$tmp/src/.tools"; fi
export HOME="$tmp/home" BEND_NO_TELEMETRY=1
cd "$tmp/src"
printf 'Archive %s\n' "$ref"
measure() {
    local label=$1
    shift
    /usr/bin/time -f "$label %e seconds, %M KiB peak RSS" "$@" make build
    stat -c '%s bytes' bin/git-inn
    bin/git-inn --version --details
}
measure cold
find "$HOME/.bend/lib" -maxdepth 1 -type d -name '0x*' -printf '%f\n' | sort
ldd bin/git-inn
mv bin/git-inn "$tmp/online"
offline=(unshare --user --map-root-user --net)
measure offline "${offline[@]}"
"$tmp/online" --version --details > "$tmp/expected"
"${offline[@]}" bin/git-inn --version --details > "$tmp/native"
"${offline[@]}" ./git-inn --version --details > "$tmp/source"
cmp "$tmp/expected" "$tmp/native"
cmp "$tmp/expected" "$tmp/source"
sha256sum "$tmp/online" bin/git-inn
