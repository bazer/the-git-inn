#!/bin/sh
# Run in the source root. An archive can itself be inside another repository.
set -eu
revision=unknown
if [ -e .git ]; then
    revision=$(unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR; git rev-parse --verify HEAD 2>/dev/null || echo unknown)
fi
compiler=$("$1" version)
release=$(cat VERSION)
printf 'git-inn %s\ncommit %s\nbend %s\n' "$release" "$revision" "${compiler#bend }"
