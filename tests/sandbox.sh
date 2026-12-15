#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

diagnose() {
    local expected=$1 rc=0
    shift
    "$cli" doctor --sandbox --json "$@" >report 2>diagnostics || rc=$?
    [[ $rc == "$expected" && ! -s diagnostics ]] || fail "expected $expected, got $rc on line ${BASH_LINENO[0]}"
    jq -e --argjson rc "$rc" '.healthy == ($rc == 0) and
        all(.checks[]; (.status == "ok" or .status == "untested") or (.remedy | length > 0))' report >/dev/null
    if grep -F -e "$tmp" -e PRIVATE report diagnostics; then fail "private data in diagnosis"; fi
}
check() {
    jq -e --arg key "$1" --arg status "$2" 'any(.checks[]; .capability==$key and .status==$status)' report >/dev/null ||
        fail "$1 expected $2"
}

diagnose 4
check discovery unavailable
check database_write untested
[[ ! -e $REPO_POOL ]]
repository seed
git clone -q --bare seed server.git
git clone -q server.git room
"$cli" --pool "$REPO_POOL" pool register room --repo demo --sync on-book >/dev/null
marker="$tmp/room/.git/repo-pool-bend.db"
git -C room show-ref >refs
sql '.dump' >before
mkdir tools minimal
export REAL_GIT=$(command -v git) MARKER="$marker" DATABASE="$db" LOG="$tmp/remote"
cat >tools/git <<'GIT'
#!/usr/bin/env bash
set -eu
for arg in "$@"; do
    case "$arg" in
        fetch) echo fetch >>"$LOG"; exit 1 ;;
        ls-remote)
            echo probe >>"$LOG"
            if [[ -f $LOG.pause ]]; then exec sleep 30; fi
            [[ $GIT_TERMINAL_PROMPT == 0 && $GIT_ASKPASS == /bin/false && $GIT_SSH_COMMAND == *BatchMode=yes* ]]
            for file in "$MARKER" "$DATABASE"; do
                sqlite3 "$file" 'BEGIN IMMEDIATE; ROLLBACK;'
            done
            ;;
    esac
done
exec "$REAL_GIT" "$@"
GIT
chmod +x tools/git
export PATH="$tmp/tools:$PATH"
diagnose 0
for key in discovery database_write marker_write git git_local session flock; do check "$key" ok; done
check remote untested
[[ ! -e remote ]]
CLI="$cli" script -qec '"$CLI" doctor --sandbox' /dev/null >terminal
grep -q "room git_local ok" terminal
"$cli" doctor --sandbox | jq -e '
    .healthy and any(.checks[]; .checkout=="room" and .capability=="git_local" and .status=="ok")' >/dev/null
unset CODEX_THREAD_ID GIT_INN_SESSION
diagnose 4
check session unavailable
diagnose 0 --session PRIVATE
export CODEX_THREAD_ID=PRIVATE
for tool in realpath dirname env test stat; do ln -s "/usr/bin/$tool" "minimal/$tool"; done
(PATH="$tmp/minimal" "$cli" doctor --sandbox --json >report 2>diagnostics && exit 1 || [[ $? == 4 ]])
check git unavailable
check flock unavailable
jq -e 'all(.checks[]; .capability != "sha256sum")' report >/dev/null
check git_local untested
touch minimal/git
(PATH="$tmp/minimal" "$cli" doctor --sandbox --json >report 2>diagnostics && exit 1 || [[ $? == 4 ]])
check git denied
rm minimal/git
ln -s "$REAL_GIT" minimal/git
ln -s "$(command -v flock)" minimal/flock
PATH="$tmp/minimal" "$cli" doctor --sandbox --json >report
jq -e '.healthy' report >/dev/null

if (( EUID != 0 )); then
    for file in "$marker" "$db"; do
        chmod 400 "$file"
        diagnose 4
        if [[ $file == "$db" ]]; then check database_write denied; else check marker_write denied; fi
        chmod 600 "$file"
        [[ ! -e $db-shm && ! -e $db-wal ]] || fail "read-only probe left SQLite sidecars"
    done
fi
python3 - "$marker" "$cli" <<'PY'
import sqlite3, subprocess, sys
db = sqlite3.connect(sys.argv[1])
db.execute("BEGIN IMMEDIATE")
with open("report", "w") as out:
    assert subprocess.run([sys.argv[2], "doctor", "--sandbox", "--json"], stdout=out).returncode == 4
db.rollback()
PY
check marker_write unavailable
[[ ! -e remote ]]
diagnose 0 --probe-remote
check remote ok
[[ $(cat remote) == probe ]]
git -C room remote set-url origin https://PRIVATE:PRIVATE@example.invalid/PRIVATE
diagnose 4 --probe-remote
check remote unavailable
[[ $(cat remote) == probe ]]
git -C room remote set-url origin "$tmp/server.git"
mv server.git offline
diagnose 0
check remote untested
[[ $(cat remote) == probe ]]
diagnose 4 --probe-remote
check remote unavailable
[[ $(wc -l <remote) == 2 ]]
touch remote.pause
diagnose 4 --probe-remote
check remote unavailable
[[ $(wc -l <remote) == 3 ]]
git -C room show-ref | cmp refs -
[[ ! -e room/.git/FETCH_HEAD ]]
sql '.dump' | cmp before -
mv "$marker" saved
diagnose 4
check marker_write unavailable
[[ ! -e $marker ]]
echo 'PASS sandbox capability reports, lock release, redaction and local-only default'
