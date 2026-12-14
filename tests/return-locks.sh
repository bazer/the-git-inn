#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

repository seed
git clone -q --bare seed origin.git
"$cli" init >/dev/null
"$cli" repo add demo --sync none >/dev/null
for name in a b; do
    git clone -q "$tmp/origin.git" "$name"
    "$cli" checkout add demo "$name" >/dev/null
done

# Interpose only in the returning process. The second scan proves the
# first saw the lock. Keep the next observation under the test's control.
mkdir tools
export REAL_FIND=$(command -v find) BARRIER="$tmp"
cat >tools/find <<'SH'
#!/bin/bash
set -eu
if [[ $1 == "$BARRIER/a/.git" ]]; then
    printf x >>"$BARRIER/scans"
    if [[ $(<"$BARRIER/scans") == xx && -e "$BARRIER/pause" ]]; then
        touch "$BARRIER/paused"
        while [[ -e "$BARRIER/pause" ]]; do sleep .005; done
    fi
fi
exec "$REAL_FIND" "$@"
SH
chmod +x tools/find

python3 - "$cli" "$db" <<'PY'
import json
import os
from pathlib import Path
import shutil
import signal
import sqlite3
import subprocess
import sys
import time

cli, database = sys.argv[1:]
db = sqlite3.connect(database, isolation_level=None)
lock = Path("a/.git/index.lock")
pause, paused, scans = map(Path, ("pause", "paused", "scans"))
env = dict(os.environ, PATH=str(Path("tools").resolve()) + ":" + os.environ["PATH"])

def git(*args):
    return subprocess.check_output(["git", "-C", "a", *args], text=True).strip()

def run(*args):
    result = subprocess.run([cli, *args], capture_output=True, timeout=30)
    assert result.returncode == 0, (args[0], result.stderr)
    return json.loads(result.stdout)

def lease():
    return db.execute("SELECT state,operation,reservation_id,owner,token FROM leases WHERE checkout='a'").fetchone()

def reserve(session):
    if session:
        assert run("book", "Return")["checkout"] == "a"
        return ["leave"], ["retry"]
    token = run("claim", "a", "--task", "Return")["token"]
    return ["release", "a", "--token", token], ["recover", "a", "--action", "release", "--token", token]

def attempt(args, action=None, reason=None):
    original = lease()[2:]
    scans.write_text("")
    paused.unlink(missing_ok=True)
    if action:
        pause.touch()
    start = time.monotonic()
    p = subprocess.Popen([cli, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         env=env, start_new_session=True)
    try:
        if action:
            while not paused.exists():
                assert p.poll() is None and time.monotonic() - start < 30, "no lock recheck"
                time.sleep(.005)
            assert lease() == ("releasing", "release", *original)
            assert lock.read_text() == "held"
            if action == "interrupt":
                os.killpg(p.pid, signal.SIGKILL)
            else:
                action()
        pause.unlink(missing_ok=True)
        out, err = p.communicate(timeout=30)
    finally:
        pause.unlink(missing_ok=True)
        if p.poll() is None:
            os.killpg(p.pid, signal.SIGKILL)
            p.wait()
    elapsed = round(1000 * (time.monotonic() - start))
    assert original[-1].encode() not in out + err
    if action == "interrupt":
        assert p.returncode < 0 and lease() == ("releasing", "release", *original)
    elif reason == "operation_changed":
        assert p.returncode == 3 and not out and json.loads(err)["error"]["code"] == reason
    elif reason:
        assert p.returncode == 4 and not out, (p.returncode, err)
        error = json.loads(err)["error"]
        assert error["code"] == "release_blocked" and error["details"]["reason"] == reason, error
        assert lease() == ("blocked", "release", *original)
    else:
        assert p.returncode == 0 and json.loads(out)["status"] == "free" and not lease(), err
    return elapsed

for session in (True, False):
    args, recover = reserve(session)
    clear = attempt(args)
    args, recover = reserve(session)
    lock.write_text("held")
    transient = attempt(args, lock.unlink)
    args, recover = reserve(session)
    lock.write_text("held")
    persistent = attempt(args, reason="git_in_progress")
    assert persistent >= 480 and 2 <= scans.stat().st_size <= 26 and lock.read_text() == "held"
    lock.unlink()
    assert run(*recover)["status"] == "free"
    print(f"PASS {args[0]} elapsed ms: clear={clear}, transient={transient}, persistent={persistent}")
    args, recover = reserve(session)
    lock.write_text("held")
    attempt(args, "interrupt")
    assert lock.read_text() == "held"
    lock.unlink()
    assert run(*recover)["status"] == "free"
    print("PASS interrupted", args[0], "retains original reservation through recovery")

def other_room():
    assert run("claim", "b", "--task", "Independent")["state"] == "claimed"
    lock.unlink()
    Path("a/draft").write_text("keep")

args, recover = reserve(True)
git("switch", "-qc", "topic")
lock.write_text("held")
attempt(args, other_room, "dirty_checkout")
assert git("branch", "--show-current") == "topic" and Path("a/draft").read_text() == "keep"
token = db.execute("SELECT token FROM leases WHERE checkout='b'").fetchone()[0]
assert run("release", "b", "--token", token)["status"] == "free"
lock.write_text("held")
attempt(recover, reason="git_in_progress")
assert scans.read_text() == "x" and lock.read_text() == "held"
lock.unlink()
Path("a/draft").rename("saved")
run(*recover)
print("PASS another room progresses and new work prevents a switch")

args, recover = reserve(False)
git("switch", "-q", "topic")
git("commit", "-q", "--allow-empty", "-m", "topic")
git("switch", "-q", "main")
git("merge", "--no-ff", "--no-commit", "topic")
lock.write_text("held")
attempt(args, reason="git_in_progress")
assert scans.read_text() == "x" and lock.read_text() == "held" and Path("a/.git/MERGE_HEAD").exists()
lock.unlink()
git("merge", "--abort")
run(*recover)
print("PASS unfinished merge takes precedence over a lock")

marker = Path("a/.git/repo-pool-bend.db")

# Observe the marker writer without competing for it. The pool writer
# keeps the return from committing until the replacement is in place.
def wait_for_gate(p):
    # The source launcher may delegate SQLite to a child process.
    info = marker.stat()
    key = f"{os.major(info.st_dev):02x}:{os.minor(info.st_dev):02x}:{info.st_ino}"
    until = time.monotonic() + 30
    while p.poll() is None and time.monotonic() < until:
        for line in Path("/proc/locks").read_text().splitlines():
            fields = line.split()
            if fields[3] == "WRITE" and fields[5] == key:
                return
        time.sleep(.005)
    raise AssertionError("return did not acquire the original marker")

def replacement_state(root):
    return [(Path(root) / ".git" / name).read_bytes()
            for name in ("HEAD", "logs/HEAD", "index", "repo-pool-bend.db")]

def swap_while_gated(args, source, transient):
    before = lease()
    subprocess.run(["git", "clone", "-q", "origin.git", "replacement"], check=True)
    subprocess.run(["git", "-C", "replacement", "switch", "-qc", "other"], check=True)
    shutil.copyfile(source, "replacement/.git/repo-pool-bend.db")
    untouched = replacement_state("replacement")
    if transient:
        Path("replacement/.git/index.lock").write_text("held")
    db.execute("BEGIN IMMEDIATE")
    with subprocess.Popen([cli, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE) as p:
        try:
            wait_for_gate(p)
            Path("a").rename("saved-a")
            Path("replacement").rename("a")
        finally:
            db.execute("ROLLBACK")
        if transient:
            time.sleep(.15)
            assert lock.read_text() == "held"
            lock.unlink()
        out, err = p.communicate(timeout=10)
    assert replacement_state("a") == untouched, args[0]
    assert p.returncode == 4 and not out, (args[0], p.returncode, err)
    error = json.loads(err)["error"]
    if error["code"] == "unavailable":
        assert lease() == before
    else:
        assert error["code"] == "release_blocked" and error["details"]["reason"] == "binding_changed", error
        assert lease() == ("blocked", "release", *before[2:])
    Path("a").rename("replacement")
    Path("saved-a").rename("a")
    shutil.rmtree("replacement")

for session in (True, False):
    args, recover = reserve(session)
    swap_while_gated(args, marker, True)
    if lease()[0] == "claimed":
        Path("a/draft").touch()
        attempt(args, reason="dirty_checkout")
        Path("a/draft").unlink()
    swap_while_gated(recover, Path("b/.git/repo-pool-bend.db"), False)
    assert run(*recover)["status"] == "free"
    print("PASS", args[0], "and", recover[0], "reject checkout replacement while waiting for the pool writer")

def replace():
    marker.rename("original")
    shutil.copyfile("original", marker)
    lock.unlink()

args, recover = reserve(True)
git("switch", "-q", "topic")
lock.write_text("held")
attempt(args, replace, "binding_changed")
assert git("branch", "--show-current") == "topic"
Path("original").replace(marker)
run(*recover)
print("PASS a copied marker cannot inherit the original checkout gate")

def replace_lease():
    db.execute("UPDATE leases SET reservation_id='different' WHERE checkout='a'")
    if clear_lock:
        lock.unlink()

for clear_lock in (True, False):
    args, recover = reserve(False)
    git("switch", "-q", "topic")
    before = lease()
    lock.write_text("held")
    attempt(args, replace_lease, "operation_changed")
    assert lease() == ("releasing", "release", "different", *before[3:])
    assert git("branch", "--show-current") == "topic"
    if not clear_lock:
        assert lock.read_text() == "held"
        lock.unlink()
    db.execute("UPDATE leases SET reservation_id=? WHERE checkout='a'", (before[2],))
    run(*recover)
print("PASS neither clearing nor timing out changes a replacement reservation")

# A second lock after switching cannot start a second wait window. The
# hook deliberately runs past the deadline and counts actual mutations.
args, recover = reserve(True)
git("switch", "-q", "topic")
hook = Path("a/.git/hooks/post-checkout")
hook.write_text('#!/bin/sh\necho switched >>"$BARRIER/switches"\nsleep .55\nprintf held >.git/index.lock\n')
hook.chmod(0o755)
lock.write_text("held")
attempt(args, lock.unlink, "git_in_progress")
assert scans.read_text() == "xxxx" and Path("switches").read_text() == "switched\n"
assert git("branch", "--show-current") == "main" and lock.read_text() == "held"
lock.unlink()
hook.unlink()
run(*recover)
print("PASS one deadline spans the switch without replaying it")
PY
