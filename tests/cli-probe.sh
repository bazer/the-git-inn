#!/usr/bin/env bash
set -eo pipefail
root=$PWD
source tests/fixture.sh
export CODEX_THREAD_ID=private-session REPO_POOL="$tmp/private-pool"
secret='--synthetic=private'
probe() {
    local expected=$1 text=$2 rc=0
    shift 2
    "$cli" "$@" >out 2>err || rc=$?
    [[ $rc == "$expected" ]] || fail "exit $rc for $1"
    if ((rc)); then
        [[ ! -s out ]] && grep -Fq -- "$text" err || fail 'wrong diagnostic'
    else
        [[ ! -s err ]] && grep -Fq -- "$text" out || fail 'wrong output'
    fi
    if grep -Fq -e "synthetic" -e "$REPO_POOL" -e "private-session" out err; then fail 'private output'; fi
}
probe 0 'Usage: git-inn book' book --help
probe 0 '<POLICY>' repo set-sync -h
probe 2 'Did you mean book?' boook
probe 2 'Did you mean set-sync?' repo set-syn
probe 2 'Did you mean --session?' book task --sesion
probe 2 'Invalid arguments' book task "--token=$secret"
probe 2 'Invalid arguments' repo set-sync demo "$secret"
probe 2 'Invalid arguments' book task --session
probe 2 'Invalid arguments' book task --session --json
probe 0 'session=environment' --json book task
CODEX_THREAD_ID="" probe 2 "Missing session" book task
probe 0 'session=argument' book --session private task --pool root
probe 0 'repo set-sync' repo --pool root set-sync demo --dry-run both
# Compatibility blockers. Revisit adoption if these results change.
probe 0 'session=argument' book task --session a --session b
probe 0 'session=argument' book task --session=a
probe 0 "session=argument" book task --session ""
probe 0 "session=environment" book "  "
probe 0 'session=environment' book task --json --json
probe 2 'Invalid arguments' --session a book task
probe 0 '#compdef git-inn' completions zsh
probe 0 'complete -c' completions fish
probe 0 'complete -F' completions bash
if command -v zsh >/dev/null; then
    "$cli" completions zsh >git-inn.zsh
    zsh -fn git-inn.zsh
fi
if command -v fish >/dev/null; then
    "$cli" completions fish >git-inn.fish
    fish --no-config -c 'source ./git-inn.fish
        for line in "git-inn bo" "git-inn repo set" "git-inn repo set-sync demo on" "git-inn book --ses"
            complete -C "$line"
        end' | cut -f1 >fish-results
    printf '%s\n' book set-sync on-claim --session | cmp - fish-results
fi
bash "$root/experiments/cli/bash.sh" "$cli" >completion
export GIT_COMPLETION=${GIT_COMPLETION:-/usr/share/bash-completion/completions/git}
source "$GIT_COMPLETION"
source ./completion

# Invoke Bash's registered functions, including Git's own command dispatcher.
reply() {
    local expected=$1 handler
    shift
    COMP_WORDS=("$@")
    COMP_CWORD=$(($# - 1))
    COMP_LINE="$*"
    COMP_POINT=${#COMP_LINE}
    COMPREPLY=()
    handler=$(complete -p "$1" | sed -E 's/.* -F ([^ ]+).*/\1/')
    "$handler" "$1" "${!#}" "${COMP_WORDS[COMP_CWORD-1]}" || :
    [[ ${COMPREPLY[*]} == "$expected" ]] || fail "$1 completion expected '$expected', got '${COMPREPLY[*]}'"
}
for form in git-inn 'git inn'; do
    read -ra cmd <<<"$form"
    reply book "${cmd[@]}" bo
    reply --session "${cmd[@]}" --pool private book --ses
    reply set-sync "${cmd[@]}" repo set
    reply on-claim "${cmd[@]}" repo set-sync demo on
    reply --dry-run "${cmd[@]}" repo set-sync demo both --d
    reply '' "${cmd[@]}" book --session ''
    reply '' "${cmd[@]}" book --token "$secret"
done
# Send actual Tab keystrokes to Readline, with stub commands to capture the
# expanded line. No Git Inn executable or pool is needed at completion time.
{
    cat <<'BASH'
source "$GIT_COMPLETION"
source ./completion
git-inn() { echo "DIRECT $*"; }
git() { echo "GIT $*"; }
BASH
    printf 'git-inn bo\t\ngit inn repo set\t\ngit inn repo set-sync demo on\t\nexit\n'
} | HISTFILE=/dev/null INPUTRC=/dev/null TERM=dumb script -qec 'bash --norc --noprofile -i' /dev/null >session
tr -d '\r' <session >lines
grep -Fxq 'DIRECT book' lines
grep -Fxq 'GIT inn repo set-sync' lines
grep -Fxq 'GIT inn repo set-sync demo on-claim' lines
[[ ! -e $REPO_POOL ]]
echo 'PASS CLI probe and Bash completion'
