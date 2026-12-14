#!/usr/bin/env bash
set -euo pipefail
suite=$(realpath "$(dirname "$0")")
source "$suite/fixture.sh"

repository seed
git clone -q --bare seed server.git
"$cli" init >/dev/null
"$cli" repo add demo >/dev/null
"$cli" repo add extra >/dev/null
for name in c5 c4 c3 c2 c1; do
    git clone -q server.git "$name"
    repo=demo
    if [[ $name == c5 ]]; then repo=extra; fi
    "$cli" checkout add "$repo" "$name" >/dev/null
done

REAL_GIT=$(command -v git)
export REAL_GIT
mkdir probes
cat >probes/git <<'SH'
#!/bin/sh
case "$MODE:$2:$3:$5" in
    interrupt:*/c?:status:*)
        echo "$$" >"${2##*/}.pid"
        exec sleep 35 ;;
    fail:*/c2:status:*)
        echo PRIVATE-ERROR >&2
        kill -TERM "$$" ;;
    timeout:*/c2:status:*) exec sleep 30 ;;
    pause:*/c1:status:*)
        touch waiting
        while [ ! -f continue ]; do sleep 0.02; done ;;
    pause:*/c2:status:*) touch sibling ;;
    refs:*/c3:rev-parse:refs/remotes/origin/main*)
        "$REAL_GIT" -C "$2" update-ref refs/remotes/origin/main HEAD ;;
esac
exec "$REAL_GIT" "$@"
SH
chmod +x probes/git
inspect() {
    local mode=$1
    shift
    MODE=$mode PATH="$tmp/probes:$PATH" "$cli" "$@" --json
}

token=$("$cli" claim c1 --task "Private lease" | jq -er .token)
touch 'c3/change-π'
mv c4 hidden
for limit in 1 2 4; do
    export REPO_POOL_INSPECTION_WORKERS=$limit
    inspect fail status --details >"full$limit" 2>"err$limit"
    inspect fail status --repo demo >"filtered$limit"
    rc=0
    inspect fail doctor >"doctor$limit" || rc=$?
    [[ $rc == 4 && ! -s err$limit ]]
    for result in full filtered doctor; do
        cmp "${result}1" "${result}${limit}"
        if grep -Fq -e "$token" -e PRIVATE-ERROR "$result$limit"; then fail 'private output'; fi
    done
done
jq -e 'map(.checkout)==["c1","c2","c3","c4","c5"] and .[0].status=="claimed"
    and .[1].note=="git_failed" and .[2].git.changes=="?? change-π"
    and .[3].status=="unavailable" and .[4].status=="free"' full4 >/dev/null
jq -e 'map(.checkout)==["c1","c2","c3","c4"]' filtered4 >/dev/null
if [[ ${INN_TEST_INSPECTION_TIMEOUT:-} == 1 ]]; then
    inspect timeout status --details | cmp full1 -
fi
mv hidden c4
rm 'c3/change-π'
"$cli" release c1 --token "$token" >/dev/null
echo 'PASS ordered status, details, filter, doctor, interrupted Git and redaction'

# Change the tracking ref between reading its object name and verifying it.
git -C c3 commit -qm advanced --allow-empty
inspect refs status | jq -e '.[2].note=="upstream_invalid" and .[2].git.upstream_head==null' >/dev/null
git -C c3 update-ref refs/heads/main HEAD^
git -C c3 update-ref refs/remotes/origin/main HEAD

unset REPO_POOL_INSPECTION_WORKERS
direct=$(realpath "$suite/../git-inn")
if [[ $cli == "$direct" || $cli == "$suite/git-inn" ]]; then
    expected=1
else
    expected=4
    mkdir minimal
    for tool in env git test stat find realpath; do
        ln -s "$(type -P "$tool")" "minimal/$tool"
    done
    PATH="$tmp/minimal" "$cli" status --json >fallback
    "$cli" status --json | cmp fallback -
fi
MODE=interrupt PATH="$tmp/probes:$PATH" python3 "$suite/inspection-interrupt.py" "$cli" "$expected"
sql "BEGIN IMMEDIATE; ROLLBACK"
for room in c{1..4}; do
    sqlite3 -batch -bail "$room/.git/repo-pool-bend.db" "BEGIN EXCLUSIVE; ROLLBACK"
    flock -n "$room/.git/repo-pool-bend.db" true
done
echo 'PASS interrupted reader leaves no live probes or locks'

# Stop one read after gate validation. Booking and returning even that same
# checkout must still work while the read is pending. With the direct source
# launcher, compile the two writers ahead of the 15-second Git deadline.
writer=("$cli")
if [[ $cli == "$direct" ]]; then
    bend="$suite/../.tools/bin/bend"
    if [[ ! -x $bend ]]; then bend=$(command -v bend); fi
    "$bend" "$suite/../src/main.bend" -o "$tmp/writer.js"
    writer=(env BUN_BE_BUN=1 "$bend" "$tmp/writer.js")
fi
inspect pause status >paused &
reader=$!
trap 'touch continue; wait "$reader" || true; rm -rf -- "$tmp"' EXIT
await_file() {
    for ((i=0; i<3000; i++)); do
        if [[ -f $1 ]]; then return; fi
        sleep 0.02
    done
    fail "missing barrier $1"
}
await_file waiting
sql "BEGIN IMMEDIATE; ROLLBACK"
sqlite3 -batch -bail c1/.git/repo-pool-bend.db "BEGIN EXCLUSIVE; ROLLBACK"
if (( expected > 1 )); then await_file sibling; fi
"${writer[@]}" book concurrent --repo demo | jq -e '.checkout=="c1"' >/dev/null
"${writer[@]}" leave | jq -e '.status=="free"' >/dev/null
[[ ! -s paused ]]
touch continue
wait "$reader"
trap 'rm -rf -- "$tmp"' EXIT
jq -e 'length==5 and all(.[]; .status=="free")' paused >/dev/null
"$cli" doctor --json | jq -e '.healthy' >/dev/null
echo 'PASS changing refs and concurrent booking and return during inspection'
