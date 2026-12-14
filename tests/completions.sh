#!/usr/bin/env bash
set -euo pipefail
export root=$PWD
completion=${GIT_COMPLETION:-/usr/share/bash-completion/completions/git}
source tests/fixture.sh
export GIT_COMPLETION=$completion HOME=$tmp XDG_CONFIG_HOME=$tmp/config XDG_DATA_HOME=$tmp/data
export HISTFILE=/dev/null INPUTRC=/dev/null TERM=dumb CODEX_THREAD_ID=private-session
"$cli" -h >help
python3 "$root/tests/completions.py" "$root"
# Confirm parser errors before discovery. Command-specific rejections and
# migration checks run separately in tests/cli.sh.
expect_error 2 usage book demo --session a --session b
expect_error 2 usage book demo --session=a
expect_error 2 usage book demo --session
expect_error 2 usage room --path
expect_error 2 usage maintenance remove --dry-run --apply

# Load stock Git completion and use a real Tab. Stub the submitted lines,
# allowing Git's own command-name lookup. Catch accidental CLI invocations.
export adapters="$HOME/.local/share/git-inn/completions"
mkdir -p "$adapters" bin
cp "$root"/completions/* "$adapters/"
printf '#!/bin/sh\ntouch "$HOME/invoked"\nexit 1\n' >bin/git-inn
chmod +x bin/git-inn
export PATH="$tmp/bin:$PATH"
touch private-session
export removal="maintenance remove demo refs/heads/topic $(printf '%040d' 1)"
cat >capture <<'SHELL'
git-inn() { echo "DIRECT $*"; }
git() {
    case $1 in
        inn|stat*) echo "GIT $*" ;;
        *) command git "$@" ;;
    esac
}
SHELL
for shell in bash zsh; do
    if [[ $shell == bash ]]; then
        run='bash --norc --noprofile -i'
        echo 'source "$GIT_COMPLETION"' >init
    else
        run='zsh -f -i'
        cat >init <<'ZSH'
if [[ -n $INN_ZSH_ROOT ]]; then
    module_path=($INN_ZSH_ROOT/lib*/zsh/*(/))
    fpath=($INN_ZSH_ROOT/share/zsh/functions/Completion{,/*(/)})
fi
autoload -Uz compinit
compinit -D -u
ZSH
    fi
    echo "source \"\$adapters/git-inn.$shell\"" >>init
    cat capture >>init
    {
        printf 'source ./init\n'
        for form in git-inn 'git inn'; do
            printf '%s room --pa\t\n' "$form"
            printf '%s room --json --pa\t\n' "$form"
            printf '%s room --path --js\t\n' "$form"
            printf '%s maintenance rem\t\n' "$form"
            printf '%s maintenance remove priv\t\n' "$form"
            printf '%s %s --ap\t\n' "$form" "$removal"
            printf '%s %s --dry\t\n' "$form" "$removal"
            printf '%s %s --dry-run --ap\t\n' "$form" "$removal"
            printf '%s bo\t\n' "$form"
            printf '%s repo set\t\n' "$form"
            printf '%s --pool "missing pool" repo set-sync demo on\t\n' "$form"
            printf '%s book "my task" --ses\t\n' "$form"
            printf '%s recover demo --token=synthetic --action rel\t\n' "$form"
            printf '%s book --session priv\t\n' "$form"
            printf '%s status --fast --json --sho\t\n' "$form"
        done
        printf 'git statu\t\nexit\n'
    } | script -qec "$run" /dev/null >session
    tr -d '\r' <session >lines
    check_line() { grep -Fxq -- "$1" lines || { cat lines; fail "$shell expected $1"; }; }
    for prefix in DIRECT 'GIT inn'; do
        check_line "$prefix room --path"
        check_line "$prefix room --json --pa"
        check_line "$prefix room --path --js"
        check_line "$prefix maintenance remove"
        check_line "$prefix maintenance remove priv"
        check_line "$prefix $removal --apply"
        check_line "$prefix $removal --dry-run"
        check_line "$prefix $removal --dry-run --ap"
        check_line "$prefix book"
        check_line "$prefix repo set-sync"
        check_line "$prefix --pool missing pool repo set-sync demo on-claim"
        check_line "$prefix book my task --session"
        check_line "$prefix recover demo --token=synthetic --action release"
        check_line "$prefix book --session priv"
        check_line "$prefix status --fast --json --sho"
    done
    check_line 'GIT status'
done

fish --no-config -c '
    source "$adapters/git-inn.fish"
    for form in git-inn "git inn"
        for line in "room --pa" "room --json --pa" "room --path --js" "maintenance rem" "maintenance remove priv" "$removal --ap" "$removal --dry" "$removal --dry-run --ap"
            complete -C "$form $line"
        end
        for line in bo "repo set" "--pool \"missing pool\" repo set-sync demo on" "book \"my task\" --ses" "recover demo --token=synthetic --action rel" "book --session priv" "status --fast --json --sho"
            complete -C "$form $line"
        end
    end
    complete -C "git statu"
' | cut -f1 >fish-results
expected=(--path remove --apply --dry-run book set-sync on-claim --session release)
printf '%s\n' "${expected[@]}" "${expected[@]}" status | cmp - fish-results
[[ ! -e $REPO_POOL && ! -e invoked ]]
echo 'PASS Bash, Zsh and Fish completion'
