"""Interactive removal in the disposable two-room cleanup fixture."""
import os
from pathlib import Path
import pty
import select
import shutil
import signal
import subprocess
import sys
import time
from contextlib import contextmanager

cli = sys.argv[1]
command = [cli, "maintenance", "remove"]
rooms = ["repo-0", "repo-1"]
named = ["repo-0", "topic/nested"]
ref = "refs/heads/topic/nested"


def git(room, *args):
    return subprocess.check_output(["git", "-C", "pool/" + room, *args], text=True).strip()


@contextmanager
def terminal(*args, env=None):
    master, slave = pty.openpty()
    process = subprocess.Popen([*command, *args], stdin=slave, stdout=slave, stderr=slave, env=env)
    data = bytearray()

    def expect(text):
        deadline = time.monotonic() + 40
        while text.encode() not in data:
            if time.monotonic() >= deadline or not select.select([master], [], [], .1)[0]:
                assert process.poll() is None and time.monotonic() < deadline, (text, data)
                continue
            data.extend(os.read(master, 65536))
        return bytes(data)

    try:
        yield process, expect, lambda line: os.write(master, line)
    finally:
        if process.poll() is None:
            process.kill()
        process.wait()
        os.close(slave)
        os.close(master)


with terminal() as (process, expect, send):
    expect("No eligible")
    assert process.wait(10) == 0

tip = git(rooms[0], "rev-parse", "main~")
base = git(rooms[0], "rev-parse", "main")
for room in rooms:
    git(room, "branch", named[1], tip)

# Neither a piped approval nor redirected review output is interactive.
master, slave = pty.openpty()
try:
    result = subprocess.run([*command, *named], input=b"y\n", stdout=slave, stderr=subprocess.PIPE, timeout=40)
    assert result.returncode == 2, result
    os.write(master, b"y\n")
    result = subprocess.run([*command, *named], stdin=slave, capture_output=True, timeout=40)
    assert result.returncode == 2 and not result.stdout, result
finally:
    os.close(slave)
    os.close(master)

for selection in [b"\n", b"1 3\n", b"1 1\n", b"1x\n"]:
    with terminal() as (process, expect, send):
        assert expect("Enter to cancel").count(b"topic/nested") == 2
        send(selection)
        expect("Cancelled")
        assert process.wait(10) == 0

with terminal("repo-0", "topic") as (process, expect, send):
    expect("No eligible")
    assert process.wait(10) == 0

for answer in [b"\n", b"n\n", b"\x04", None]:
    with terminal(*named) as (process, expect, send):
        review = expect("[y/N]")
        assert tip.encode() in review and b"repo-1" not in review
        if answer is None:
            process.send_signal(signal.SIGINT)
            assert process.wait(10) != 0
        else:
            send(answer)
            expect("Cancelled")
            assert process.wait(10) == 0
    assert git(rooms[0], "rev-parse", ref) == tip

with terminal(*named) as (process, expect, send):
    expect("[y/N]")
    subprocess.run([cli, "book", "concurrent", "--session", "other"], check=True, stdout=subprocess.PIPE, timeout=40)
    send(b"y\n")
    expect("reserved")
    assert process.wait(10) == 0
    subprocess.run([cli, "leave", "--session", "other"], check=True, stdout=subprocess.PIPE, timeout=40)

# Each moved comparison still contains the reviewed branch.
comparisons = ["refs/heads/main", "refs/remotes/origin/main"]
for changed in [comparisons[:1], comparisons[1:], comparisons]:
    with terminal(*named) as (process, expect, send):
        expect("[y/N]")
        for target in changed:
            git(rooms[0], "update-ref", target, tip)
        send(b"y\n")
        expect("comparison_changed" if changed == comparisons else "Skipped")
        assert process.wait(10) == 0
        assert git(rooms[0], "rev-parse", ref) == tip
        for target in changed:
            git(rooms[0], "update-ref", target, base)

with terminal() as (process, expect, send):
    expect("Enter to cancel")
    git(rooms[0], "update-ref", ref, base)
    send(b"1 2\n")
    assert expect("[y/N]").count(tip.encode()) == 2
    send(b"y\n")
    expect("tip_changed")
    expect("Removed topic/nested from repo-1")
    assert process.wait(20) == 0
assert git(rooms[0], "rev-parse", ref) == base
assert not git(rooms[1], "branch", "--list", named[1])
assert not Path("pool/repo-1/.git/logs", ref).exists()
with terminal(*named) as (process, expect, send):
    assert base.encode() in expect("[y/N]")
    send(b"y\n")
    expect("Removed topic/nested from repo-0")
    assert process.wait(20) == 0
assert not git(rooms[0], "branch", "--list", named[1])
# Refuse only the second transaction, after the first room has committed.
for room in rooms:
    git(room, "branch", "partial", tip)
shim = Path("partial-shim").resolve()
shim.mkdir()
wrapper = shim / "git"
wrapper.write_text(r"""#!/bin/sh
case "$2 $*" in
    */repo-1\ *" update-ref --stdin") exit 1 ;;
esac
exec "$REAL_GIT" "$@"
""")
wrapper.chmod(0o755)
env = dict(os.environ, PATH=f"{shim}:{os.environ['PATH']}", REAL_GIT=shutil.which("git"))
with terminal(env=env) as (process, expect, send):
    expect("Enter to cancel")
    send(b"1 2\n")
    expect("[y/N]")
    send(b"y\n")
    expect("Removed partial from repo-0")
    expect("Failed to remove partial from repo-1")
    assert process.wait(20) == 4
assert not git(rooms[0], "branch", "--list", "partial")
assert git(rooms[1], "rev-parse", "partial") == tip
git(rooms[1], "branch", "-d", "partial")
print("PASS terminal selection, cancellation, frozen comparisons, concurrent booking and partial removal")
