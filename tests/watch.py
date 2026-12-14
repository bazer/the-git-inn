#!/usr/bin/env python3
"""Unix PTY integration tests; uses only disposable pools and Git repositories."""
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import signal
import sqlite3
import struct
import subprocess
import sys
import tempfile
import termios
import time

CLI = str(Path(sys.argv[1]).resolve())
ENV = {key: value for key, value in os.environ.items() if not key.startswith(("GIT_", "REPO_POOL"))}
ENV.update(TERM="xterm-256color", GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1",
           GIT_TERMINAL_PROMPT="0", GIT_ALLOW_PROTOCOL="file", NO_COLOR="1")


def run(root, *args):
    result = subprocess.run(args, cwd=root, env=ENV, text=True, capture_output=True, timeout=20)
    if result.returncode:
        raise AssertionError(f"Command failed ({result.returncode}): {result.stderr}")
    return result.stdout


def cli(root, *args):
    return json.loads(run(root, CLI, *args, "--pool", str(root), "--json"))


class Terminal:
    def __init__(self, root, *args):
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 18, 120, 0, 0))
        self.before = termios.tcgetattr(slave)
        self.slave = slave
        self.process = subprocess.Popen([CLI, *args, "--pool", str(root)], cwd=root,
                                        env=ENV, stdin=slave, stdout=slave, stderr=slave)
        self.data = b""

    def drain(self, timeout=.1):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if select.select([self.master], [], [], max(0, end - time.monotonic()))[0]:
                try:
                    chunk = os.read(self.master, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                self.data += chunk

    def expect(self, text, timeout=14):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            self.drain(.1)
            if text.encode() in self.data:
                return
            if self.process.poll() is not None:
                break
        raise AssertionError(f"Missing {text!r}; terminal tail: {self.data[-2500:]!r}")

    def send(self, keys):
        self.drain(.1)
        self.data = b""
        os.write(self.master, keys)

    def close(self, sig=None, key=b"q"):
        if sig:
            self.process.send_signal(sig)
        else:
            self.send(key)
        self.process.wait(timeout=5)
        self.restored()
        assert self.process.returncode == (0 if key == b"q" and not sig else 130), self.data[-2000:]

    def restored(self):
        self.drain(.2)
        assert b"\x1b[?1049l" in self.data, "Alternate screen was not restored"
        assert b"\x1b[?25h" in self.data, "Cursor was not restored"
        assert termios.tcgetattr(self.slave) == self.before, "Terminal input flags were not restored"
        assert b"\x1b[?7h" in self.data, "Line wrapping was not restored"

    def dispose(self):
        if self.process.poll() is None:
            self.process.kill()
            self.process.wait(timeout=5)
        os.close(self.master)
        os.close(self.slave)


with tempfile.TemporaryDirectory(prefix="git-inn-terminal-") as temporary:
    root = Path(temporary)
    checkout = root / "work"
    checkout.mkdir()
    run(root, "git", "init", "--initial-branch=main", str(checkout))
    run(checkout, "git", "config", "user.name", "Terminal tests")
    run(checkout, "git", "config", "user.email", "tests@example.invalid")
    (checkout / "README").write_text("fixture")
    run(checkout, "git", "add", "README")
    run(checkout, "git", "commit", "-m", "Initial")
    cli(root, "init", "--name", "Terminal tests", "--time-zone", "Europe/Madrid")
    cli(root, "repo", "add", "demo", "--sync", "none")
    cli(root, "checkout", "add", "demo", str(checkout))
    for index in range(7):
        lease = cli(root, "claim", "work", "--owner", "terminal-owner", "--task", f"full-task-marker-{index}")
        cli(root, "release", "work", "--owner", "terminal-owner", "--token", lease["token"])

    terminal = Terminal(root, "status", "--fast", "--watch", "--interval", ".15")
    try:
        terminal.expect("GIT UNCHECKED")
        terminal.expect("unreserved")
        terminal.send(b"\r")
        terminal.expect('"readiness": "unchecked"')
        terminal.close()
    finally:
        terminal.dispose()
    print("PASS fast watch labels unchecked rooms and details")

    terminal = Terminal(root, "history", "--watch", "--interval", ".15")
    try:
        terminal.expect("THE GIT INN")
        terminal.expect("LIVE")
        terminal.expect("Europe/Madrid")
        assert b"\x1b[96m" not in terminal.data, "NO_COLOR ignored"
        terminal.send(b"\x1b[B")
        terminal.expect("BROWSING")
        # A concurrent writer shifts the selected row without changing it.
        extra = cli(root, "claim", "work", "--owner", "new", "--task", "incoming")
        cli(root, "release", "work", "--owner", "new", "--token", extra["token"])
        terminal.data = b""
        terminal.expect("incoming")
        terminal.send(b"\r")
        terminal.expect("HISTORY DETAILS")
        terminal.expect("full-task-marker-6")
        terminal.expect('"sequence": 26')
        terminal.send(b"\x1b")
        terminal.expect("BROWSING")
        terminal.send(b"d")
        terminal.expect("details on")
        terminal.expect("release_started")
        terminal.send(b"\x1b[F")
        terminal.expect("BROWSING")
        terminal.send(b"\x1b[H")
        terminal.expect("LIVE")
        terminal.send(b"\r")
        terminal.expect("HISTORY DETAILS")
        terminal.send(b"l")
        terminal.expect("LIVE")
        terminal.data = b""
        lease = cli(root, "claim", "work", "--owner", "another-process", "--task", "fresh-live-event")
        terminal.expect("fresh-live-event")
        fcntl.ioctl(terminal.master, termios.TIOCSWINSZ, struct.pack("HHHH", 12, 80, 0, 0))
        terminal.data = b""
        terminal.expect("LIVE")
        terminal.close()
        print("PASS interactive history, details, live updates, resize and terminal restoration")
    finally:
        terminal.dispose()

    terminal = Terminal(root, "status", "--watch", "--interval", ".15")
    try:
        terminal.expect("claimed")
        terminal.expect("Updated")
        terminal.expect("Europe/Madrid")
        terminal.expect("RECENT HISTORY")
        terminal.close(sig=signal.SIGTERM)
        print("PASS status watch and SIGTERM terminal restoration")
    finally:
        terminal.dispose()

    # Watch turns off ISIG. An input byte and an externally delivered
    # interrupt therefore reach two different paths in the runtime.
    for sig in (None, signal.SIGINT):
        terminal = Terminal(root, "history", "--watch")
        try:
            terminal.expect("LIVE")
            terminal.close(sig=sig, key=b"\x03")
        finally:
            terminal.dispose()
    print("PASS Ctrl+C and SIGINT terminal restoration")

    database = root / ".repo-pool-bend/pool.db"
    with sqlite3.connect(database) as db:
        db.execute("""UPDATE events SET source_id='private-id',source_json='{"reservation_id":"other"}'
                      WHERE sequence=(SELECT max(sequence) FROM events)""")
    terminal = Terminal(root, "history", "--watch", "--interval", ".15")
    try:
        terminal.expect("LIVE")
        terminal.send(b"\r")
        terminal.expect("HISTORY DETAILS")
        terminal.send(b"\x1b[F")
        terminal.expect("legacy-")
        assert b"private-id" not in terminal.data
        terminal.close()
        print("PASS private imported IDs stay out of watch details")
    finally:
        terminal.dispose()

    # Exercise keyset navigation above the 32-bit boundary. Use gaps so
    # sequence arithmetic cannot be mistaken for row offsets.
    base = 2 ** 40
    insert = """INSERT INTO events(sequence,at,kind,checkout,reservation_id,owner,task,operation)
                VALUES(?,1735689600000,'claimed','work','id','pager',?,'')"""
    with sqlite3.connect(database) as db:
        db.executemany(insert, ((base + 2*i, f"page-task-{i:05}") for i in range(16400)))

    terminal = Terminal(root, "history", "work", "--owner", "pager", "--watch", "--interval", ".15")
    try:
        terminal.expect("page-task-16399")
        terminal.send(b"\x1b[6~")
        terminal.expect("page-task-16386")
        terminal.send(b"\x1b[6~")
        terminal.expect("page-task-16373")
        terminal.send(b"\r")
        terminal.expect(f'"sequence": {base + 2*16373}')
        terminal.send(b"\x1b[F")
        terminal.expect('"head":')
        with sqlite3.connect(database) as db:
            db.execute(insert, (base + 32800, "new-live-task"))
        terminal.data = b""
        terminal.expect('"head":')
        assert b"new-live-task" not in terminal.data
        terminal.send(b"\x1b")
        terminal.expect("page-task-16373")
        terminal.send(b"\x1b[5~")
        terminal.expect("page-task-16386")
        terminal.send(b"\x1b[F")
        terminal.expect("page-task-00000")
        terminal.send(b"\x1b[5~")
        terminal.expect("page-task-00013")
        terminal.send(b"\x1b[H")
        terminal.expect("new-live-task")
        terminal.close()
    finally:
        terminal.dispose()

    terminal = Terminal(root, "history", "work", "--owner", "pager", "--watch", "--interval", ".15",
                        "--before", str(base + 200), "--limit", "42")
    try:
        terminal.expect("page-task-00099")
        assert b"page-task-00100" not in terminal.data
        terminal.send(b"\x1b[F")
        terminal.expect("page-task-00058")
        assert b"page-task-00057" not in terminal.data
        terminal.send(b"\r")
        terminal.expect(f'"sequence": {base + 116}')
        terminal.close()
        print("PASS large history, selection, frozen details, sequence gaps and bounded navigation")
    finally:
        terminal.dispose()

    terminal = Terminal(root, "history", "--watch", "--interval", ".15")
    try:
        terminal.expect("LIVE")
        with sqlite3.connect(database) as db:
            db.execute("ALTER TABLE events RENAME TO unavailable_events")
        terminal.process.wait(timeout=8)
        terminal.restored()
        assert terminal.process.returncode == 1
        assert b'"code":"sqlite_error"' in terminal.data.split(b"\x1b[?1049l")[-1]
        print("PASS refresh failure preserves the diagnostic and restores the terminal")
    finally:
        terminal.dispose()
