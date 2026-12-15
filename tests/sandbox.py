#!/usr/bin/env python3
"""Exercise a staged installation in fresh Linux namespaces, without a shell."""
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile

PROJECT = Path(__file__).resolve().parents[1]
FIXTURE = {
    "PATH": "/usr/bin:/bin",
    "GIT_CONFIG_GLOBAL": "/dev/null",
    "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_ALLOW_PROTOCOL": "file",
    "GIT_TERMINAL_PROMPT": "0",
    "GIT_AUTHOR_NAME": "Fixture",
    "GIT_COMMITTER_NAME": "Fixture",
    "GIT_AUTHOR_EMAIL": "test@example.invalid",
    "GIT_COMMITTER_EMAIL": "test@example.invalid",
}


def git(cwd, *args):
    return subprocess.check_output(["git", *args], env=FIXTURE, cwd=cwd,
                                   text=True, timeout=30).strip()


def trial(root):
    prefix = root / "installed"
    pool = root / "agent pool"
    remote = root / "origin.git"
    database = pool / ".repo-pool-bend" / "pool.db"
    pool.mkdir()
    subprocess.run(["make", "--no-print-directory", "install", f"DESTDIR={prefix}",
                    "PREFIX=/opt/inn"], cwd=PROJECT, check=True)
    binary = prefix / "opt/inn/bin/git-inn"

    def setup(*args):
        subprocess.run([binary, *args], cwd=pool, env=FIXTURE, check=True,
                       stdout=subprocess.DEVNULL, timeout=30)

    git(root, "init", "-q", "-b", "main", "seed")
    git(root / "seed", "commit", "-q", "--allow-empty", "-m", "Initial")
    git(root, "clone", "-q", "--bare", "seed", remote)
    setup("--pool", pool, "pool", "create", remote, "1", "--repo", "demo")
    rooms = [pool / "repo-0", pool / "repo-1"]

    def reservations():
        with sqlite3.connect(database.as_uri() + "?mode=ro", uri=True) as db:
            return db.execute("SELECT checkout, state, reservation_id, token "
                              "FROM leases ORDER BY checkout").fetchall()

    def invoke(session, *args, cwd=pool, offline=False, blocked=False, via_git=False):
        # The CLI inherits only a stable identity and non-secret host settings.
        # Each call has a new /tmp, no terminal, and no access to the user's home.
        command = ["bwrap", "--unshare-all", "--die-with-parent", "--new-session",
                   "--clearenv", "--ro-bind", "/usr", "/usr", "--dev", "/dev",
                   "--proc", "/proc", "--tmpfs", "/tmp", "--dir", "/etc",
                   "--ro-bind", prefix / "opt/inn", "/opt/inn", "--bind", pool, pool]
        for name in ("bin", "lib", "lib64"):
            path = Path("/") / name
            if path.is_symlink():
                command += ["--symlink", os.readlink(path), path]
            elif path.exists():
                command += ["--ro-bind", path, path]
        if not offline:
            command += ["--ro-bind", remote, remote]
        for key, value in {"PATH": "/opt/inn/bin:/usr/bin:/bin", "HOME": "/tmp",
                           "CODEX_THREAD_ID": session, "GIT_CONFIG_NOSYSTEM": "1",
                           "GIT_ALLOW_PROTOCOL": "file"}.items():
            command += ["--setenv", key, value]
        command += ["--chdir", cwd, "--"]
        command += ["git", "inn"] if via_git else ["/opt/inn/bin/git-inn"]
        before = reservations()
        run = subprocess.run([*command, *args], stdin=subprocess.DEVNULL,
                             capture_output=True, timeout=30)
        for *_, token in before + reservations():
            assert token.encode() not in run.stdout + run.stderr, "credential in output"
        expected = 4 if blocked else 0
        if run.returncode != expected:
            raise AssertionError(f"{args[0]} exited {run.returncode}, expected {expected}")
        return run.stdout

    a, b = rooms
    report = json.loads(invoke("alpha", "doctor", "--sandbox"))
    assert report["healthy"] and any(check["capability"] == "database_write" and check["status"] == "ok"
                                     for check in report["checks"])
    instructions = invoke("alpha", "instructions")
    assert len(instructions.splitlines()) == 7 and bytes(pool) in instructions
    assert b"alpha" not in instructions
    invoke("alpha", "book", "First task")  # Lose the first response.
    saved = reservations()
    assert len(saved) == 1 and saved[0][:2] == (a.name, "claimed")
    assert bytes(a) in invoke("alpha", "book", "First task")
    assert reservations() == saved
    assert bytes(b) in invoke("alpha", "pool", "expand", "to", "2")
    assert reservations() == saved
    assert bytes(b) in invoke("beta", "book", "Second task")
    assert json.loads(invoke("beta", "room", "--json", cwd=a))["path"] == str(b)
    assert json.loads(invoke("alpha", "room", "--json"))["path"] == str(a)
    assert bytes(a) in invoke("alpha", "resume", cwd=a)
    assert bytes(b) in invoke("beta", "resume", cwd=b, via_git=True)
    assert b"claimed" in invoke("alpha", "status")
    for room in rooms:
        git(room, "switch", "-q", "-c", "topic")
        git(room, "commit", "-q", "--allow-empty", "-m", room.name)
    commits = [git(room, "rev-parse", "HEAD") for room in rooms]
    (a / "unsaved").write_text("keep this")
    invoke("alpha", "leave", blocked=True)
    assert reservations()[0][:2] == (a.name, "blocked")
    assert (a / "unsaved").read_text() == "keep this"
    git(a, "add", "unsaved")
    git(a, "commit", "-qm", "Save work")
    commits[0] = git(a, "rev-parse", "HEAD")
    invoke("alpha", "retry", offline=True)
    invoke("beta", "leave", offline=True)
    assert not reservations()
    invoke("alpha", "book", "Offline claim", offline=True, blocked=True)
    assert [(row[0], row[1]) for row in reservations()] == [(a.name, "blocked")]
    invoke("alpha", "retry", offline=True, blocked=True)
    assert bytes(a) in invoke("alpha", "retry")
    invoke("alpha", "leave")
    assert not reservations()
    for room, commit in zip(rooms, commits):
        assert git(room, "branch", "--show-current") == "main"
        assert git(room, "rev-parse", "topic") == commit
    setup("doctor")
    print("PASS isolated installed CLI, two sessions, lost output, offline return and both retries")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="git inn sandbox ") as temporary:
        trial(Path(temporary).resolve())
