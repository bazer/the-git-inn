#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed private-origin.git
git clone -q "$tmp/private-origin.git" "room Å"
register_room "room Å" --repo demo --name c1
export PATH="$(dirname "$cli"):$PATH"
python3 - "$cli" "$db" <<'PY'
import fcntl
import json
import os
import pty
import sqlite3
import struct
import subprocess
import sys
import termios
from pathlib import Path

cli, database = sys.argv[1:]
room = Path("room Å").resolve()
task = "Private task"
secret = None
master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 12, 16, 0, 0))
os.set_blocking(master, False)


def run(*args, git=False, pipe=False, code=0):
    command = ["git", "inn"] if git else [cli]
    result = subprocess.run([*command, *args], stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE if pipe else slave,
                            stderr=subprocess.PIPE, timeout=60)
    out = result.stdout
    if not pipe:
        out = b""
        while True:
            try:
                out += os.read(master, 8192)
            except BlockingIOError:
                break
    assert result.returncode == code, (args[0], result.returncode)
    assert not (out if code else result.stderr)
    text = (result.stderr if code else out).decode().replace("\r\n", "\n")
    assert "private-origin" not in text and (not secret or secret not in text)
    assert "\x1b" not in text and "\u202e" not in text
    if not pipe and "--json" not in args and args[0] not in ("room", "status"):
        assert task not in text and not text.startswith("{")
    return text


def switch(*args):
    subprocess.run(["git", "-C", room, "switch", "-q", *args], check=True)


booked = f"Booked c1 (claimed)\n{room}\n"
returned = "Returned c1 (free)\n"
# Even an empty NO_COLOR disables automatic styling on a real terminal.
os.environ.update(TERM="xterm-256color", NO_COLOR="")
assert "free" in run("status")
assert "Did you mean git inn book?" in run("boook", code=2)
assert "Expected git inn book TASK" in run("book", code=2)
assert "Healthy" in run("doctor")
assert "Git unchecked" in run("status", "c1", "--fast")
assert "c1  demo  free" in run("status", "c1")
first = run("book", task, pipe=True)
with sqlite3.connect(database) as db:
    secret = db.execute("SELECT token FROM leases").fetchone()[0]
assert secret not in first
assert first == run("book", task, "--json", git=True)
lease = json.loads(first)
assert lease["path"] == str(room) and lease["state"] == "claimed" and lease["task"] == task
assert run("book", task, git=True) == booked
assert "another --session" in run("book", "other", code=3)
assert json.loads(run("book", "other", git=True, pipe=True, code=3))["error"]["code"] == "session_conflict"
switch("-c", "topic/日本語")
assert run("resume") == f"Resumed c1 (claimed)\nBranch: topic/日本語\n{room}\n"
lookup = run("room")
assert str(room) in lookup.splitlines() and "topic/日本語" in lookup and "c1" in lookup
assert json.loads(run("room", "--json", git=True))["branch"] == "topic/日本語"
assert run("room") == f"c1  demo  topic/日本語\n{room}\n"
switch("-c", "hidden-" + secret)
assert "[private]" in run("room")
assert json.loads(run("room", "--json"))["branch"] == "[private]"
assert json.loads(run("resume", "--json"))["branch"] == "[private]"
assert json.loads(run("status", "c1", "--json"))[0]["git"]["branch"] == "[private]"
assert "[private]" in run("resume", git=True)
switch("-c", "unsafe\u202ebranch")
assert "unsafe branch" in run("resume")
switch("--detach")
assert "Branch: detached HEAD" in run("resume", git=True)
assert json.loads(run("resume", pipe=True))["branch"] is None
switch("main")
assert run("leave", git=True) == returned

origin = Path("private-origin.git")
offline = origin.rename("offline")
for command in [("book", task), ("retry",)]:
    error = run(*command, git=command[0] == "retry", code=4)
    assert "Check remote access" in error and "git inn retry" in error
assert "git inn retry" in run("resume", code=4)
offline.rename(origin)
assert run("retry") == booked
switch("-c", "saved-task")
draft = room / "unsaved"
draft.touch()
assert "before returning the room" in run("status", "c1")
assert "Save your changes" in run("leave", code=4)
blocked = run("status", "c1")
assert "unsaved" in blocked and "still booked" in blocked and blocked.count("git inn retry") == 1
assert "git inn retry" in run("retry", git=True, code=4)
assert json.loads(run("retry", "--json", code=4))["error"]["code"] == "release_blocked"
draft.unlink()
# A clean task branch is expected during retry. The saved return error
# still explains why the reservation is blocked.
blocked = run("status", "c1")
assert "Reason  dirty checkout" in blocked and "wrong branch" not in blocked
assert run("retry", git=True) == returned
assert run("book", task) == booked
assert json.loads(run("leave", pipe=True, git=True))["status"] == "free"
# Never present a different, sanitized path as a usable working directory.
unsafe = Path("room\x1b[2Jname")
subprocess.run(["git", "clone", "-q", str(origin.resolve()), unsafe], check=True)
subprocess.run([cli, "--pool", os.environ["REPO_POOL"], "pool", "register", unsafe, "--repo", "demo", "--name", "a0"],
               stdout=subprocess.DEVNULL, check=True)
assert "Path contains controls" in run("book", task)
assert json.loads(run("book", task, "--json"))["path"] == str(unsafe.resolve())
assert run("leave") == "Returned a0 (free)\n"
# A terminal gets readable growth summaries, including the no-op case.
growth = run("--pool", "fresh", "pool", "create", str(origin.resolve()), "--repo", "api")
assert "api  1 room\n" in growth and "Added  " in growth and "[]" not in growth
assert "book TASK --repo api" in growth
growth = run("--pool", "fresh", "pool", "expand", "to", "2")
assert "api  2 rooms\n" in growth and "repo-1" in growth and "Added [" not in growth
assert "Added" not in run("--pool", "fresh", "pool", "expand", "to", "1")
# Room numbers remain legible even when the repository needs clipping.
run("--pool", "fresh", "pool", "create", str(origin.resolve()), "2", "--repo", "backend")
for width in (40, 52, 70, 80, 100, 120):
    table = run("--pool", "fresh", "status", "--table", "--width", str(width), pipe=True)
    lines = table.splitlines()
    assert "Repo" in lines[0] and all(len(line) <= width for line in lines), table
    assert [line.split()[0] for line in lines[1:]] == [f"repo-{i}" for i in range(4)], table
    assert all(line.split()[1] == "backend" for line in lines[-2:]), table
os.close(slave)
os.close(master)
PY
echo 'PASS narrow session output, repeat booking, branches, recovery and JSON'
