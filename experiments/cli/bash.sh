#!/usr/bin/env bash
# Generate a script to source after Git's bash completion. Git dispatches
# "git inn" to _git_inn, the very name cli generates for "git-inn".
set -eo pipefail
"${1:-./bin/cli-probe}" completions bash | sed 's/_git_inn/_git_inn_direct/g'
cat <<'BASH'
_git_inn() {
    # Git enables filename fallback and nospace. Never offer local files
    # for free text such as session names.
    compopt +o default +o bashdefault +o nospace 2>/dev/null || :
    local index=${__git_cmd_idx:-1}
    local COMP_CWORD=$((COMP_CWORD - index))
    local -a COMP_WORDS=("${COMP_WORDS[@]:index}")
    _git_inn_direct
}
BASH
