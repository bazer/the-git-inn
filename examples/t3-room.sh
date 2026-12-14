#!/usr/bin/env bash
# Opt-in agent example. Supply the session and path from your own booking
# and the repository and branch names you expect. See docs/t3.md.
set -euo pipefail
if (( $# != 6 )); then
    echo 'Usage: t3-room.sh POOL SESSION LOCAL_REPO REPOSITORY BOOKED_PATH BRANCH' >&2
    exit 2
fi
pool=$1 session=$2 repo=$3 repository=$4 path=$5 branch=$6
[[ $pool == /* && $path == /* && -n ${session//[[:space:]]/} &&
   -n $repo && -n $repository && -n $branch ]] || exit 2

# Keep Git in the selected clone even when called from a Git subprocess.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
      GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE CODEX_THREAD_ID
room=$(git-inn --pool "$pool" room --json --session "$session" --repo "$repo")
jq -e -s --arg path "$path" --arg repository "$repository" --arg branch "$branch" '
    length == 1 and (.[0] | .state == "claimed" and .path == $path and
    .repository == $repository and .branch == $branch and .base != $branch)
' <<<"$room" >/dev/null

[[ $(git -C "$path" rev-parse --show-toplevel) == "$path" ]]
[[ $(git -C "$path" symbolic-ref -q HEAD) == "refs/heads/$branch" ]]
head=$(git -C "$path" rev-parse --verify 'HEAD^{commit}')
jq -c --arg head "$head" '{checkout,path,repository,branch,base,head:$head}' <<<"$room"
