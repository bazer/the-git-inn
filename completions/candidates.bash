# Read completed arguments only, NUL-separated on stdin. Never put the
# command line (which may contain a token) in another process's argv.
# Only literals from the vocabulary below can become candidates.
flags='--json --path --apply --show-tokens --help -h --version --details --include-heartbeats --watch --table --fast --sandbox --probe-remote --dry-run --legacy-stopped'
values='--rooms --source --pool --name --base-branch --remote --sync --repo --owner --task --session --prefer --token --action --limit --stale-minutes --before --root --interval --width --color --time-zone'
used=' '
pending=
args=()
policies='both on-claim none ff-only'
fixed_values() {
    case $1 in
        --sync) echo "$policies" ;;
        --action) echo 'claim release' ;;
        --color) echo 'auto always never' ;;
    esac
}
has() { [[ $used == *" $1 "* ]]; }
while IFS= read -r -d '' word; do
    if [[ $pending ]]; then
        [[ $word && $word != --* ]] || exit 0
        choices=$(fixed_values "$pending")
        if [[ $choices ]]; then
            [[ $word != *[[:space:]]* && " $choices " == *" $word "* ]] || exit 0
        fi
        pending=
        continue
    fi
    case $word in
        --token=?*) word=--token ;;
        -*) [[ $word != *[[:space:]]* ]] || exit 0
            if [[ " $values " == *" $word "* ]]; then
                pending=$word
            elif [[ " $flags " != *" $word "* ]]; then
                exit 0
            fi ;;
        *) args+=("$word"); continue ;;
    esac
    has "$word" && exit 0
    used+="$word "
done
if has --help || has -h || has --version; then
    has --path && exit 0
    if has --version && ! has --details; then echo --details; fi
    exit 0
fi

# Reject conflicting input and suppress every alternative to a chosen flag.
excluded=$used
exclusive() {
    local option chosen=
    for option; do
        if has "$option"; then
            [[ -z $chosen ]] || exit 0
            chosen=$option
            excluded+="$* "
        fi
    done
}
exclusive --path --json
exclusive --apply --dry-run
exclusive --json --watch --table
exclusive --dry-run --legacy-stopped
exclusive --show-tokens --fast
exclusive --show-tokens --table --watch
exclusive --interval --json --table

# Match positional words separately because the CLI allows interleaved
# options. A colon consumes one free argument without suggesting a value.
# Only advertise dependent options once the prerequisite is present.
offer() {
    local pattern=$1 options="--pool $2" i=0 part option next=
    [[ $pattern == instructions ]] || options+=" --json"
    for option in $used; do
        [[ " $options " == *" $option "* ]] || return 0
    done
    for part in $pattern; do
        if (( i == ${#args[@]} )); then
            [[ $part == : ]] || next=$part
            break
        fi
        [[ $part == : || $part == "${args[i]}" ]] || return 0
        ((++i))
    done
    # Removal accepts any number of complete CHECKOUT REF TIP triples.
    # Stay silent while the caller is typing a private selection.
    if [[ $pattern == 'maintenance remove' && $i == 2 ]]; then
        (( ${#args[@]} > 2 && (${#args[@]} - 2) % 3 == 0 )) || return 0
    else
        (( i == ${#args[@]} )) || return 0
    fi
    if [[ $pending ]]; then
        fixed_values "$pending"
        return 0
    fi
    [[ -z $next ]] || echo "$next"
    for option in $options; do
        [[ $excluded == *" $option "* ]] && continue
        case $option in
            --apply|--dry-run) [[ $pattern != 'maintenance remove' || $i == 2 ]] || continue ;;
            --interval) has --watch || continue ;;
            --show-tokens) has --json || continue ;;
            --probe-remote) has --sandbox || continue ;;
            --session) [[ $pattern != doctor ]] || has --sandbox || continue ;;
        esac
        echo "$option"
    done
}

vocabulary() {
    if (( ! ${#args[@]} )) && [[ ! $pending ]] && ! has --path; then
        echo '-h --help --version'
    fi
    offer init '--name --time-zone'
    offer 'setup :' '--rooms --repo --base-branch --remote --sync'
    offer expand '--rooms --repo --source --table'
    offer doctor '--sandbox --session --probe-remote'
    offer maintenance '--repo'
    offer 'maintenance remove' '--dry-run --apply'
    offer instructions '--repo'
    offer 'import :' '--root --repo --dry-run --legacy-stopped'
    offer 'repo add :' '--base-branch --remote --sync'
    offer 'repo list'
    for policy in $policies; do offer "repo set-sync : $policy" '--dry-run'; done
    offer 'checkout add : :' '--name'
    offer 'checkout list'
    offer 'book :' '--repo --session'
    offer room '--repo --session --path'
    for command in resume leave retry; do offer "$command" '--repo --session'; done
    offer 'claim auto' '--task --repo --owner --prefer'
    if [[ ${args[1]} != auto ]]; then offer 'claim :' '--task --repo --owner --token'; fi
    offer 'heartbeat :' '--token --owner'
    offer 'release :' '--token --owner'
    offer 'recover :' '--action --token --owner'
    local view='--repo --details --table --watch --interval --width --color'
    offer status "$view --fast --show-tokens --stale-minutes"
    offer 'history :' "$view --owner --limit --before --include-heartbeats"
}

# Multiple possible commands can offer the same flag.
declare -A emitted
for candidate in $(vocabulary); do
    if [[ ! ${emitted[$candidate]} ]]; then
        printf '%s\n' "$candidate"
        emitted[$candidate]=1
    fi
done
