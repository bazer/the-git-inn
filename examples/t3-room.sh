#!/usr/bin/env bash
# Opt-in agent example. Supply the session and path from your own booking
# and the checkout, repository and branch names you expect. See docs/integrations/t3.md.
set -euo pipefail
if (( $# != 6 && $# != 7 )); then
    echo 'Usage: t3-room.sh POOL SESSION CHECKOUT REPOSITORY BOOKED_PATH BRANCH [REVIEWED_HEAD]' >&2
    exit 2
fi
pool=$1 session=$2 checkout=$3 repository=$4 path=$5 branch=$6
[[ $pool == /* && $path == /* && -n ${session//[[:space:]]/} &&
   -n $checkout && -n $repository && -n $branch ]] || exit 2

# Keep Git in the selected clone even when called from a Git subprocess.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
      GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE CODEX_THREAD_ID \
      GIT_PREFIX GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
export GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1
lookup() { git-inn --pool "$pool" room --json --session "$session"; }
room=$(lookup)
jq -e -s --arg checkout "$checkout" --arg path "$path" --arg repository "$repository" --arg branch "$branch" '
    length == 1 and (.[0] | .state == "claimed" and .checkout == $checkout and .path == $path and
    .repository == $repository and .branch == $branch and .base != $branch)
' <<<"$room" >/dev/null

# Keep raw Git diagnostics private and reject a switch during inspection.
ref="refs/heads/$branch"
branch_tip() {
    local oid
    oid=$(git -C "$path" show-ref --verify --hash "$ref") || return 1
    [[ $(git -C "$path" cat-file -t "$oid") == commit ]] || return 1
    printf '%s\n' "$oid"
}
{
    [[ $(git -C "$path" rev-parse --show-toplevel) == "$path" ]]
    [[ $(git -C "$path" symbolic-ref -q --no-recurse HEAD) == "$ref" ]]
    head=$(branch_tip)
    [[ $# == 6 || $head == "$7" ]]
    fresh=$(lookup)
    [[ $fresh == "$room" ]]
    tip=$(branch_tip)
    [[ $tip == "$head" ]]
    [[ $(git -C "$path" symbolic-ref -q --no-recurse HEAD) == "$ref" ]]
} 2>/dev/null
jq -c --arg head "$head" '{checkout,path,repository,branch,base,head:$head}' <<<"$room"
