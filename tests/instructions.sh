#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

expect_failure() {
    local code=$1 rc=0
    shift
    "$cli" instructions "$@" >out 2>err || rc=$?
    [[ $rc == 2 && ! -s out ]]
    jq -e --arg code "$code" '.error.code==$code' err >/dev/null
}

export CODEX_THREAD_ID='private-session-name'
export REPO_POOL="$tmp/team's pool"
"$cli" init >/dev/null
"$cli" repo add backend --sync none >/dev/null
printf 'local instructions\n' >"$REPO_POOL/AGENTS.md"
"$cli" instructions >guide
[[ $(wc -l <guide) == 7 ]]
! grep -Fq "$CODEX_THREAD_ID" guide || fail 'session identity in instructions'
"$cli" repo add other --sync none >/dev/null
expect_failure repo_required
expect_failure repo_not_found --repo missing
expect_failure usage --json
REPO_POOL="$tmp/unrelated" "$cli" --pool "$REPO_POOL" instructions --repo backend >selected
cmp guide selected
printf 'local instructions\n' | cmp - "$REPO_POOL/AGENTS.md"

# Parse the four exact shell invocations as data. Do not evaluate generated text.
repository c1
"$cli" checkout add backend c1 >/dev/null
python3 - "$REPO_POOL" "$cli" <<'PY'
from pathlib import Path
import os
import re
import shlex
import subprocess
import sys

commands = [shlex.split(text) for text in re.findall(r"`(git inn [^`]+)`", Path("guide").read_text())]
prefix = ["git", "inn", "--pool", sys.argv[1]]
assert commands == [prefix + args for args in (
    ["book", "Describe the task", "--repo", "backend"], ["resume"], ["leave"], ["retry"])]

# Execute only the exact, checked argument vectors, once per fresh process.
env = dict(os.environ, REPO_POOL="/nonexistent/project")
binary = sys.argv[2]
def run(index, blocked=False):
    result = subprocess.run([binary, *commands[index][2:]], env=env, capture_output=True,
                            timeout=30, stdin=subprocess.DEVNULL)
    assert result.returncode == (4 if blocked else 0), (index, result.returncode)
    return result.stdout

room = Path("c1").resolve()
assert bytes(room) in run(0)
assert bytes(room) in run(1)
(room / "draft").write_text("unsaved")
run(2, blocked=True)
assert (room / "draft").read_text() == "unsaved"
(room / "draft").unlink()
assert b"free" in run(3)
run(0)
assert b"free" in run(2)
PY
export REPO_POOL="$tmp/"'a`b``c'
"$cli" init >/dev/null
"$cli" repo add demo --sync none >/dev/null
"$cli" instructions >quoted
grep -Fq '````git inn --pool' quoted
export REPO_POOL="$tmp/"$'bad\npath'
"$cli" init >/dev/null
"$cli" repo add demo --sync none >/dev/null
expect_failure usage
echo 'PASS seven-line project instructions, quoting, selection and privacy'
