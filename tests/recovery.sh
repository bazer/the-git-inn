#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed origin.git
git clone -q "$tmp/origin.git" room
register_room room --repo demo

check() {
    jq -e --argjson active "$1" --arg text "$2" '
        .error.details.checkout=="room" and .error.details.reservation_active==$active
        and (.error.details.next|contains($text)) and (.error.message|contains($text))' err >/dev/null
}

touch room/draft
expect_error 3 no_checkout book "Dirty preflight"
"$cli" status | jq -e '.[0].note=="dirty_checkout" and .[0].lease==null' >/dev/null
rm room/draft
mv room hidden
expect_error 3 no_checkout book "Missing clone"
"$cli" status | jq -e '.[0].status=="unavailable" and .[0].lease==null' >/dev/null
mv hidden room
echo 'PASS unavailable and dirty checkout preflight without a reservation'

"$cli" book "Keep files" >/dev/null
token=$(sql 'SELECT token FROM leases')
expect_error 3 no_session leave --session stranger
[[ $(sql 'SELECT state FROM leases') == claimed ]]
printf 'save me' >'room/draft file'
touch $'room/unsafe\033[2Jname'
expect_error 4 release_blocked leave
check true 'Save your changes'
jq -e '.error.details.reason=="dirty_checkout" and (.error.details.changes|contains("draft file"))
    and (.error.details.next|contains("git inn retry"))' err >/dev/null
if grep -Fq -e "$token" -e $'\033' err; then fail 'unsafe release error'; fi
touch "room/$token"
expect_error 4 release_blocked retry
if grep -Fq "$token" err; then fail 'credential in changed filenames'; fi
rm "room/$token" $'room/unsafe\033[2Jname'
git -C room switch -q -c work
git -C room add 'draft file'
git -C room commit -qm 'Keep draft'
"$cli" retry | jq -e '.status=="free"' >/dev/null
[[ $(git -C room show 'work:draft file') == 'save me' ]]
echo 'PASS session isolation, redacted filenames, preservation and release recovery'

mv origin.git offline
expect_error 4 claim_blocked book "Offline"
check true 'Check remote access'
jq -e '.error.details.reason=="fetch_failed" and (.error.details.next|contains("git inn retry"))' err >/dev/null
mv offline origin.git
"$cli" retry >/dev/null
"$cli" leave >/dev/null
"$cli" doctor | jq -e .healthy >/dev/null
echo 'PASS fetch failure, original claim response and successful recovery'

# A terminal receives actionable text for session commands. Explicit JSON
# still goes to stderr, with the original code and no credentials.
python3 - "$cli" "$db" <<'PY'
import json
import os
import pty
import sqlite3
import subprocess
import sys
from pathlib import Path

cli, database = sys.argv[1:]
master, slave = pty.openpty()
def error(*args, expected):
    result = subprocess.run([cli, *args], stdout=slave, stderr=subprocess.PIPE,
                            timeout=30, stdin=subprocess.DEVNULL)
    assert result.returncode == expected, (args, result.returncode)
    assert b"\x1b" not in result.stderr
    return result.stderr.decode()

try:
    assert "git inn book" in error("resume", expected=3)
    subprocess.run([cli, "book", "Test recovery"], stdout=subprocess.DEVNULL, check=True)
    with sqlite3.connect(database) as db:
        secret = db.execute("SELECT token FROM leases").fetchone()[0]
    with sqlite3.connect("room/.git/repo-pool-bend.db") as marker:
        marker.execute("BEGIN IMMEDIATE")
        busy = error("leave", expected=3)
        assert "Wait" in busy and "git inn retry" not in busy
        info = json.loads(error("leave", "--json", expected=3))["error"]
        assert info["code"] == "busy" and info["details"]["reservation_active"]
    Path("room/important").write_text("keep")
    message = error("leave", expected=4)
    assert message.count("git inn retry") == 1
    assert all(x in message for x in ("room", "Save your changes", "important"))
    assert not message.startswith("{") and secret not in message and "recover with" not in message
    pending = json.loads(error("resume", "--json", expected=4))["error"]
    assert pending["code"] == "session_pending" and "git inn retry" in pending["details"]["next"]
    assert secret not in json.dumps(pending)
    Path("room/important").rename("preserved")
    subprocess.run([cli, "retry"], stdout=subprocess.DEVNULL, check=True)
    assert Path("preserved").read_text() == "keep"
finally:
    os.close(slave)
    os.close(master)
PY
echo 'PASS terminal recovery guidance, busy marker, JSON override and session retry'
