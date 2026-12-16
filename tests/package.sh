#!/usr/bin/env bash
set -euo pipefail
version=$(cat VERSION)
tag=v$version
revision=$(git rev-parse HEAD)
if bash scripts/package.sh "$tag.1" "$revision" "$1"; then
    echo 'Accepted a mismatched release tag' >&2
    exit 1
fi
if bash scripts/package.sh "$tag" deadbeef "$1"; then
    echo 'Accepted a mismatched commit' >&2
    exit 1
fi
bash scripts/package.sh "$tag" "$revision" "$1"
# Exercise the packaged copy against existing history outside the source tree.
bash tests/migrations.sh "bin/$tag/git-inn-$tag-linux-x86_64"
if [[ -n ${INN_TEST_060:-} ]]; then
    bash tests/upgrade-060.sh "bin/$tag/git-inn-$tag-linux-x86_64" "$INN_TEST_060"
fi
if [[ -n ${INN_TEST_070:-} ]]; then
    bash tests/upgrade-060.sh "bin/$tag/git-inn-$tag-linux-x86_64" "$INN_TEST_070" 0.7.0
fi
cd "bin/$tag"
sha256sum --check SHA256SUMS
cmp ../git-inn "git-inn-$tag-linux-x86_64"
echo 'PASS release tag, revision, checksum and packaged CLI'
