"""Optional two-worker trial. Only the disposable mirror serves the pool."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time


def check(ok, step):
    if not ok:
        raise SystemExit(f"FAIL {step}")


def pilot(root, source, base, binary):
    pool = root / "pool"
    mirror = root / "mirror.git"
    env = dict(PATH=os.environ["PATH"], HOME=str(root), GIT_CONFIG_NOSYSTEM="1",
               GIT_ALLOW_PROTOCOL="file", GIT_TERMINAL_PROMPT="0",
               GIT_AUTHOR_NAME="Pilot", GIT_AUTHOR_EMAIL="pilot@example.invalid",
               GIT_COMMITTER_NAME="Pilot", GIT_COMMITTER_EMAIL="pilot@example.invalid")
    if "BEND_LIBSQLITE" in os.environ:
        env["BEND_LIBSQLITE"] = os.environ["BEND_LIBSQLITE"]

    def run(step, cwd, *args, expected=0, discard=False):
        start = time.monotonic()
        result = subprocess.run(args, cwd=cwd, env=env, text=True,
                                stdout=subprocess.DEVNULL if discard else subprocess.PIPE,
                                stderr=subprocess.PIPE)
        print(f"{step}: {(time.monotonic() - start) * 1000:.0f} ms")
        check(result.returncode == expected, f"{step} (exit {result.returncode})")
        return result.stderr if expected else result.stdout

    def inn(step, *args, session=None, **options):
        # Start each invocation in a new shell, without inherited pool or session.
        command = [binary, "--pool", pool, *args, "--json"]
        if session:
            command.extend(["--session", session])
        data = run(step, pool if pool.exists() else root,
                   "sh", "-c", 'exec "$@"', "pilot", *command, **options)
        try:
            return json.loads(data) if data is not None else None
        except json.JSONDecodeError:
            raise SystemExit(f"FAIL {step} (invalid JSON)") from None

    print(run("identity", root, binary, "--version", "--details").strip())
    for topic in ("commands", "pool", "status", "pool create", "book", "room", "resume", "leave", "retry"):
        help_text = run("help " + topic, root, "sh", "-c", 'exec "$@"', "pilot",
                        binary, "help", *topic.split())
        check(("book" if topic == "commands" else topic) in help_text, "help " + topic)
    run("mirror", root, "git", "clone", "--bare", "--no-local", "--", source, mirror)
    head = run("base", mirror, "git", "rev-parse", "--verify", f"refs/heads/{base}^{{commit}}").strip()
    inn("create", "pool", "create", mirror, "2", "--base-branch", base)

    inventory = inn("initial configuration", "pool")

    def book(worker, discard=False):
        return inn("book " + worker, "book", "Pilot " + worker, session=worker, discard=discard)

    with ThreadPoolExecutor(2) as workers:
        lost = workers.submit(book, "one", True)
        second = workers.submit(book, "two")
        lost.result()
        other = second.result()
    before = inn("inspect bookings", "status")
    check(len(before) == 2 and all(row["status"] == "claimed" for row in before), "two bookings")
    check(inn("booked configuration", "pool") == inventory, "unchanged configuration")
    first = book("one")
    rooms = {}
    for worker, booking in [("one", first), ("two", other)]:
        path = Path(booking["path"])
        check(path in (pool / "repo-0", pool / "repo-1") and not path.is_symlink()
              and (path / ".git").is_dir() and booking["state"] == "claimed"
              and any(row["path"] == str(path) and row["checkout"] == booking["checkout"]
                      and row["lease"]["owner"] == worker and
                      row["lease"]["reservation_id"] == booking["reservation_id"]
                      for row in before), "booking continuity")
        rooms[worker] = path
    check(len(set(rooms.values())) == 2, "independent rooms")

    for worker, path in rooms.items():
        selected = inn("initial room " + worker, "room", session=worker)
        check(selected["path"] == str(path) and selected["branch"] == base,
              "verify booked clone before editing")

    def work(worker):
        path = rooms[worker]
        branch = "pilot-" + worker
        run("branch " + worker, path, "git", "switch", "-qc", branch)
        resumed = inn("resume " + worker, "resume", session=worker)
        selected = inn("room " + worker, "room", session=worker)
        for result in (resumed, selected):
            check(result["path"] == str(path) and result["branch"] == branch
                  and result["state"] == "claimed", "fresh shell selection")
        with (path / "pilot-note.txt").open("x") as note:
            note.write(worker)
        run("stage " + worker, path, "git", "add", "--force", "--", "pilot-note.txt")
        if worker == "one":
            error = inn("dirty return", "leave", session=worker, expected=4)["error"]
            check(error["code"] == "release_blocked" and error["details"]["reason"] == "dirty_checkout",
                  "dirty return")
            check(any(row["status"] == "blocked" and row["lease"]["operation"] == "release"
                      and row["lease"]["reservation_id"] == first["reservation_id"]
                      for row in inn("blocked lease", "status")), "retained lease")
        run("save " + worker, path, "git", "commit", "-qm", "Save pilot note")
        return run("saved commit " + worker, path, "git", "rev-parse", "HEAD").strip()

    with ThreadPoolExecutor(2) as workers:
        commits = dict(zip(rooms, workers.map(work, rooms)))
    check(inn("blocked configuration", "pool") == inventory, "unchanged while blocked")
    mirror.rename(root / "offline")
    for worker, path in rooms.items():
        action = "retry" if worker == "one" else "leave"
        check(inn("offline " + action, action, session=worker)["status"] == "free", action)
        check(run("branch", path, "git", "branch", "--show-current").strip() == base
              and run("head", path, "git", "rev-parse", "HEAD").strip() == head
              and run("task tip", path, "git", "rev-parse", f"refs/heads/pilot-{worker}").strip() == commits[worker]
              and run("saved note", path, "git", "show", f"pilot-{worker}:pilot-note.txt") == worker,
              "base and saved branch")
    final = inn("final status", "status")
    check(len(final) == 2 and all(row["status"] == "free" and row["lease"] is None for row in final)
          and inn("returned configuration", "pool") == inventory
          and inn("doctor", "doctor")["healthy"], "final pool")
    print("PASS two workers, lost reply, fresh shells, blocked retry, offline returns and saved work")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="trusted local public Git repository")
    parser.add_argument("base", help="local branch in source")
    parser.add_argument("--cli", type=Path, default=Path("bin/git-inn"))
    args = parser.parse_args()
    check(args.source.is_dir() and args.cli.is_file(), "local source and executable required")
    with tempfile.TemporaryDirectory() as folder:
        try:
            pilot(Path(folder).resolve(), args.source.resolve(), args.base, args.cli.resolve())
        except OSError as error:
            raise SystemExit(f"FAIL filesystem or process error ({error.errno})") from None
