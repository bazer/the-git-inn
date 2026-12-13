#!/usr/bin/env python3
"""Measure a Linux CLI in an isolated pool. Use a matching binary for setup."""
import argparse
import csv
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import signal
import sqlite3
import statistics
import struct
import subprocess
import sys
import tempfile
import termios
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("cli", type=Path)
parser.add_argument("--setup", type=Path)
parser.add_argument("--reference", action="store_true")
parser.add_argument("--runs", type=int, default=3)
parser.add_argument("--sizes", nargs="+", type=int, default=[10, 50, 100])
parser.add_argument("--trace", action="store_true", help="count execs in a separate run with strace")
parser.add_argument("--compare-status", action="store_true", help="compare full and fast status on the same clones")
args = parser.parse_args()
if args.reference and args.compare_status:
    parser.error("the reference CLI does not implement status --fast")
if args.runs < 1 or min(args.sizes) < 1:
    parser.error("runs and sizes must be positive")
cli = args.cli.resolve()
setup = (args.setup or cli).resolve()
env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "REPO_POOL", "CODEX_"))}
env.update(GIT_ALLOW_PROTOCOL="file", GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1",
           GIT_AUTHOR_NAME="Fixture", GIT_AUTHOR_EMAIL="test@example.invalid",
           GIT_COMMITTER_NAME="Fixture", GIT_COMMITTER_EMAIL="test@example.invalid",
           GIT_AUTHOR_DATE="2025-01-01T00:00:00Z", GIT_COMMITTER_DATE="2025-01-01T00:00:00Z",
           TERM="xterm-256color", NO_COLOR="1", DOTNET_CLI_TELEMETRY_OPTOUT="1",
           REPO_POOL_OWNER="bench")
output = csv.writer(sys.stdout, lineterminator="\n")


def run(*cmd):
    subprocess.run(cmd, check=True, cwd=root, env=env, stdout=subprocess.DEVNULL, timeout=60)


def seed(count):
    with sqlite3.connect(database) as db:
        db.execute("DELETE FROM events")
        for i in range(count):
            fields = ("released", f"c{i % size:03}", str(i), f"user{i % 8}", "Sample task")
            if args.reference:
                db.execute("INSERT INTO events(id,at,kind,repository,checkout,reservation_id,owner,task,details) "
                           "VALUES(?, '2025-01-01T00:00:00.0000000+00:00', ?, 'demo', ?, ?, ?, ?, '{}')",
                           (str(i), *fields))
            else:
                db.execute("INSERT INTO events(at,kind,checkout,reservation_id,owner,task,operation) "
                           "VALUES(1735689600000, ?, ?, ?, ?, ?, 'release')", fields)


def watch_frame(master):
    data = b""
    until = time.monotonic() + 60
    while b"Updated " not in data:
        if not select.select([master], [], [], max(0, until - time.monotonic()))[0]:
            raise TimeoutError("watch did not refresh")
        data += os.read(master, 65536)
    assert b"Refresh error" not in data and b"LIVE" in data


def measure(cmd, trace=False, watch=False):
    # The trace pass is excluded from all time and memory measurements.
    with tempfile.TemporaryDirectory(dir=root) as tmp, tempfile.TemporaryFile() as out:
        prefix = ["strace", "-ff", "-qq", "-e", "trace=execve,execveat", "-s", "1",
                  "-o", tmp + "/exec"] if trace else []
        prefix += ["/usr/bin/time", "-f", "%M", "-o", tmp + "/rss"]
        master, slave = pty.openpty()
        try:
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 120, 0, 0))
            started = time.monotonic()
            proc = subprocess.Popen([*prefix, cli, *cmd], cwd=root, env=env, stdin=slave,
                                    stdout=slave if watch else out, stderr=out, start_new_session=True)
            frames = []
            try:
                if watch:
                    for key in [b"l", b"l", b"l", b"q"]:
                        watch_frame(master)
                        frames.append(time.monotonic() - started)
                        time.sleep(.06)
                        started = time.monotonic()
                        os.write(master, key)
                if watch:
                    proc.wait(timeout=120)
                else:
                    proc.wait()
                elapsed = time.monotonic() - started
                if proc.returncode:
                    raise RuntimeError(f"{cmd[0]} exited with {proc.returncode}")
            finally:
                if proc.returncode is None:
                    # Stop descendants of the timing wrapper, including the PTY client.
                    os.killpg(proc.pid, signal.SIGKILL)
                    proc.wait()
        finally:
            os.close(slave)
            os.close(master)
        out.seek(0)
        data = out.read()
        # Count each PID with a successful exec once. Omit time and the client.
        children = sum(any(line.endswith("= 0") for line in path.read_text().splitlines())
                       for path in Path(tmp).glob("exec.*")) - 2 if trace else 0
        return frames or [elapsed], int(Path(tmp, "rss").read_text()), children, data


def sample(task, trace):
    commands = {"startup": ["--version"], "status": ["status", "--json"],
                "fast": ["status", "--fast", "--json"],
                "history": ["history", "--owner", "user1", "--limit", "30", "--json"],
                "watch": ["history", "--watch", "--interval", "10"],
                "cycle": ["claim", "c000", "--task", "bench", "--json"]}
    times, rss, children, data = measure(commands[task], trace, task == "watch")
    if task == "cycle":
        token = json.loads(data)["token"]
        tail, peak, count, _ = measure(["release", "c000", "--token", token, "--json"], trace)
        times[0] += tail[0]
        rss = max(rss, peak)
        children += count
        with sqlite3.connect(database) as db:
            db.execute("DELETE FROM events WHERE owner='bench'")
    return times, rss, children


def benchmark(task):
    rows = [sample(task, False) for _ in range(args.runs)]
    children = sample(task, True)[2] if args.trace else ""
    first = statistics.median(times[0] for times, *_ in rows)
    more = [t for times, *_ in rows for t in times[1:]]
    output.writerow([size, events, task, args.runs, round(1000 * first, 2),
                     round(1000 * statistics.median(more), 2) if more else "",
                     max(rss for _, rss, _ in rows), children])
    sys.stdout.flush()


output.writerow(["clones", "events", "task", "runs", "median_ms", "refresh_ms", "peak_KiB", "children"])
with tempfile.TemporaryDirectory(prefix="inn-bench-") as directory:
    root = Path(directory)
    env.update(REPO_POOL=str(root / "pool"), DOTNET_CLI_HOME=directory)
    database = root / "pool" / (".repo-pool" if args.reference else ".repo-pool-bend") / "pool.db"
    run("git", "init", "-q", "-b", "main", "seed")
    run("git", "-C", "seed", "commit", "-q", "--allow-empty", "-m", "Fixture")
    run("git", "clone", "-q", "--bare", "seed", "remote.git")
    run(setup, "--pool", env["REPO_POOL"], "init", "--name", "bench")
    run(setup, "repo", "add", "demo")
    size = events = 0
    benchmark("startup")
    for target in sorted(args.sizes):
        for number in range(size, target):
            name = f"c{number:03}"
            run("git", "clone", "-q", str(root / "remote.git"), name)
            run(setup, "checkout", "add", "demo", str(root / name))
        size = target
        if args.compare_status:
            benchmark("status")
            benchmark("fast")
            continue
        for events in [0, 16400]:
            seed(events)
            for task in ["status", "history", "watch", "cycle"]:
                benchmark(task)
