# Source after Git's Bash completion. Git dispatches "git inn" to _git_inn.
_git_inn_candidates=${BASH_SOURCE[0]%/*}/candidates.bash
[[ $_git_inn_candidates == /* ]] || _git_inn_candidates=$PWD/$_git_inn_candidates

_git_inn_direct() {
    local start=${1:-1} candidate mode=empty
    [[ -z ${words[cword]} ]] || mode=commands
    [[ ${words[cword]} != -* ]] || mode=options
    COMPREPLY=()
    while IFS= read -r candidate; do
        [[ $candidate == "${words[cword]}"* ]] && COMPREPLY+=("$candidate")
    done < <(
        if (( cword > start )); then
            printf '%s\0' "${words[@]:start:cword-start}"
        fi | /bin/bash -p "$_git_inn_candidates" "$mode"
    )
    return 0
}
_git_inn() {
    compopt +o default +o bashdefault +o nospace 2>/dev/null || :
    _git_inn_direct "$(( ${__git_cmd_idx:-1} + 1 ))"
}
_git_inn_standalone() {
    local cur words cword prev
    _get_comp_words_by_ref -n =: cur words cword prev
    _git_inn_direct 1
}
complete -F _git_inn_standalone git-inn
