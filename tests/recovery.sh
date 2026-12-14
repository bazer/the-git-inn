#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed origin.git
git clone -q "$tmp/origin.git" room
"$cli" init >/dev/null
"$cli" repo add demo >/dev/null
"$cli" checkout add demo room >/dev/null

check() {
    jq -e --argjson active "$1" --arg text "$2" '
        .error.details.checkout=="room" and .error.details.reservation_active==$active
        and (.error.details.next|contains($text)) and (.error.message|contains($text))' err >/dev/null
}

touch room/draft
expect_error 4 not_ready claim room --task "Dirty preflight"
check false 'Save your changes'
rm room/draft
mv room hidden
expect_error 4 unavailable claim room --task "Missing clone"
check false 'git inn doctor'
mv hidden room
echo 'PASS unavailable and dirty checkout advice without a reservation'

token=$("$cli" claim room --task "Keep files" | jq -er .token)
expect_error 3 not_owner release room --token wrong
check true 'original owner'
printf 'save me' >'room/draft file'
touch $'room/unsafe\033[2Jname'
expect_error 4 release_blocked release room --token "$token"
check true 'Save your changes'
jq -e '.error.details.reason=="dirty_checkout" and (.error.details.changes|contains("draft file"))
    and (.error.details.next|contains("--action release"))' err >/dev/null
if grep -Fq -e "$token" -e $'\033' err; then fail 'unsafe release error'; fi
touch "room/$token"
expect_error 4 release_blocked recover room --action release --token "$token"
if grep -Fq "$token" err; then fail 'credential in changed filenames'; fi
rm "room/$token" $'room/unsafe\033[2Jname'
git -C room switch -q -c work
git -C room add 'draft file'
git -C room commit -qm 'Keep draft'
"$cli" recover room --action release --token "$token" | jq -e '.status=="free"' >/dev/null
[[ $(git -C room show 'work:draft file') == 'save me' ]]
echo 'PASS ownership advice, redacted filenames, preservation and release recovery'

mv origin.git offline
expect_error 4 claim_blocked claim room --task "Offline"
check true 'Check remote access'
jq -e '.error.details.reason=="fetch_failed" and (.error.details.next|contains("--action claim"))' err >/dev/null
token=$(jq -er .error.details.reservation.token err)
mv offline origin.git
"$cli" recover room --action claim --token "$token" >/dev/null
"$cli" release room --token "$token" >/dev/null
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
    assert all(x in message for x in ("room", "Save your changes", "important", "git inn retry"))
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
