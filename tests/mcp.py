"""Exercise the MCP transport against two independent local clones."""
import json
import os
from pathlib import Path
import select
import shutil
import sqlite3
import subprocess as sp
import tempfile
from contextlib import contextmanager

CLI = Path("bin/git-inn").resolve()
SERVER = Path("experiments/mcp/serve").resolve()
RED = "worker-secret-red"
BLUE = "worker-secret-blue"
TASK = "private task α"
INIT = dict(protocolVersion="2025-11-25", capabilities={}, clientInfo=dict(name="fixture", version="1"))
INITIALIZED = dict(jsonrpc="2.0", method="notifications/initialized")
READ = {"current_room", "checkout_target", "pool_status", "pool_maintenance"}
WRITE = {"book_room", "resume_room", "leave_room"}


if "/" in os.environ.get("BEND", ""):
    os.environ["BEND"] = str(Path(os.environ["BEND"]).resolve())


def run(*argv):
    return sp.check_output(argv, text=True, timeout=20).strip()


def launch(session, write=False, repo="backend"):
    args = [SERVER, "--pool", pool, "--repo", repo, "--session", session]
    return args + (["--allow-mutations", TASK] if write else [])


class Client:
    def __init__(self, process):
        self.p = process
        self.seq = 0

    def send(self, doc):
        self.p.stdin.write((json.dumps(doc) + "\n").encode())
        self.p.stdin.flush()

    def receive(self):
        assert select.select([self.p.stdout], [], [], 10)[0], "no protocol reply"
        line = self.p.stdout.readline().decode()
        assert line and all(secret not in line for secret in secrets)
        msg = json.loads(line)
        assert msg["jsonrpc"] == "2.0"
        return msg

    def request(self, method, params):
        self.seq += 1
        self.send(dict(jsonrpc="2.0", id=self.seq, method=method, params=params))
        msg = self.receive()
        assert msg["id"] == self.seq
        return msg

    def call(self, name, error=None):
        msg = self.request("tools/call", dict(name=name, arguments={}))
        result = msg["result"]
        assert result["isError"] == bool(error), result
        data = result["structuredContent"]
        assert json.loads(result["content"][0]["text"]) == data
        if error:
            assert data == {"error": error}, data
        return data


@contextmanager
def connection(session, write=False):
    with sp.Popen(launch(session, write), stdin=sp.PIPE, stdout=sp.PIPE,
                  stderr=sp.PIPE, bufsize=0) as p:
        try:
            yield Client(p)
            p.stdin.close()
            assert p.wait(timeout=10) == 0
            assert not p.stdout.read() and not p.stderr.read()
        finally:
            if p.poll() is None:
                p.kill()


@contextmanager
def worker(session, write=False):
    with connection(session, write) as client:
        init = client.request("initialize", INIT)
        assert init["result"]["protocolVersion"] == INIT["protocolVersion"]
        client.send(INITIALIZED)
        assert client.request("ping", {})["result"] == {}
        tools = client.request("tools/list", {})["result"]["tools"]
        assert {t["name"] for t in tools} == (READ | WRITE if write else READ)
        for t in tools:
            assert t["inputSchema"] == dict(type="object", properties={}, additionalProperties=False)
        yield client


def snapshot():
    return (list(db.iterdump()), [(run("git", "-C", path, "show-ref"),
            run("git", "-C", path, "symbolic-ref", "HEAD"),
            [f.read_bytes() for f in path.glob(".git/FETCH_HEAD")]) for path in rooms])


def gated(client):
    assert client.request("ping", {})["result"] == {}
    assert client.request("tools/list", {})["error"]["code"] == -32600
    for name in READ | WRITE:
        assert client.request("tools/call", dict(name=name))["error"]["code"] == -32600


def lifecycle():
    before = snapshot()
    with connection(RED, True) as client:
        gated(client)
        client.send(dict(jsonrpc="2.0", id="probe", method="ping"))
        assert client.receive() == dict(jsonrpc="2.0", id="probe", result={})
        client.send(INITIALIZED)
        client.send(dict(jsonrpc="2.0", method="initialize", params=INIT))
        client.send(dict(jsonrpc="2.0", id="missing", method="initialize"))
        assert client.receive()["error"]["code"] == -32602
        for bad in [{}, None, [], dict(INIT, protocolVersion=""), dict(INIT, protocolVersion=1),
                    dict(INIT, capabilities=[]), dict(INIT, clientInfo={}),
                    dict(INIT, clientInfo=dict(name="fixture", version=False)),
                    *[{k: v for k, v in INIT.items() if k != key} for key in INIT]]:
            assert client.request("initialize", bad)["error"]["code"] == -32602
        client.send(dict(jsonrpc="2.0", id=0, method="initialize", params=INIT, result={}))
        assert client.receive()["error"]["code"] == -32600
        client.send(INITIALIZED)
        gated(client)
        assert client.request("initialize", INIT)["result"]["protocolVersion"] == INIT["protocolVersion"]
        assert client.request("initialize", INIT)["error"]["code"] == -32600
        assert client.request("notifications/initialized", {})["error"]["code"] == -32600
        for extra in [dict(params=None), dict(params=[]), dict(params={"_meta": 1}),
                      dict(params={"session": BLUE}), dict(result={})]:
            client.send(dict(INITIALIZED, **extra))
        gated(client)
        client.send(dict(INITIALIZED, params={"_meta": {}}))
        client.call("current_room", "no_session")
    assert snapshot() == before

    for version in ["2025-03-26", "2025-06-18", "future"]:
        with connection(RED, True) as client:
            init = client.request("initialize", dict(INIT, protocolVersion=version, _meta={}))
            expected = INIT["protocolVersion"] if version == "future" else version
            assert init["result"]["protocolVersion"] == expected
            client.send(INITIALIZED)
            client.send(INITIALIZED)
            assert client.request("initialize", INIT)["error"]["code"] == -32600
            result = client.request("tools/call", dict(name="current_room", _meta={"progressToken": 0}))["result"]
            assert result["isError"] and ("structuredContent" in result) == (version != "2025-03-26")
    assert snapshot() == before


def targets():
    # Simulate the host retaining a reviewed selection outside the worker.
    path, other = rooms
    branch = "topic/red"
    run("git", "-C", other, "switch", "-qc", branch, "main")
    run("git", "-C", path, "switch", "-q", "main")
    with worker(RED) as red, worker(BLUE) as blue:
        red.call("checkout_target", "target_changed")
        run("git", "-C", path, "switch", "-q", branch)
        tip = run("git", "-C", path, "rev-parse", "HEAD")
        common = run("git", "-C", path, "rev-parse", "main")
        run("git", "-C", path, "update-ref", "refs/heads/" + branch, common)
        before = snapshot()
        reviewed = dict(path=str(path), checkout=path.name, repository="backend",
                        branch=branch, head=common, base="main", state="claimed")
        peer = dict(reviewed, path=str(other), checkout=other.name)
        assert blue.call("checkout_target") == peer
        assert red.call("checkout_target") == reviewed
    with worker(RED) as reconnect:
        result = reconnect.request("tools/call", dict(name="checkout_target",
                                   _meta={"session": BLUE, "path": str(other)}))["result"]
        assert result["structuredContent"] == reviewed
        assert snapshot() == before
        # A tag whose short name is the full branch ref cannot stand in for it.
        run("git", "-C", path, "tag", "refs/heads/" + branch, common)
        run("git", "-C", path, "update-ref", "-d", "refs/heads/" + branch)
        reconnect.call("checkout_target", "target_changed")
        run("git", "-C", path, "update-ref", "-d", "refs/tags/refs/heads/" + branch)
        run("git", "-C", path, "update-ref", "refs/heads/" + branch, tip)
        assert reconnect.call("checkout_target") == dict(reviewed, head=tip)
        run("git", "-C", path, "switch", "-q", "--detach")
        reconnect.call("checkout_target", "target_changed")
        run("git", "-C", path, "switch", "-q", branch)
        run("git", "-C", path, "remote", "set-url", "origin", "https://SECRET@github.com/other/demo")
        reconnect.call("checkout_target", "remote_changed")
        run("git", "-C", path, "remote", "set-url", "origin", root / "server.git")
        run("git", "-C", other, "switch", "-q", "topic/blue")

    # Advance the same ref just after Git has printed the old object ID.
    shim = root / "git"
    shim.write_text("""#!/bin/sh
set -eu
"$REAL_GIT" "$@"
if [ "${3:-}" = show-ref ] && [ "${6:-}" = refs/heads/topic/red ]; then
    if [ -e "$RACE_DB" ]; then
        sqlite3 "$RACE_DB" "PRAGMA defer_foreign_keys=ON; BEGIN;
            UPDATE leases SET reservation_id='replacement' WHERE checkout='repo-0';
            UPDATE sessions SET reservation_id='replacement' WHERE checkout='repo-0';
            COMMIT;"
    else
        "$REAL_GIT" -C "$2" update-ref refs/heads/topic/red refs/heads/main
    fi
fi
""")
    shim.chmod(0o755)
    original = os.environ["PATH"]
    database = pool / ".repo-pool-bend/pool.db"
    os.environ.update(REAL_GIT=shutil.which("git"), PATH=str(root) + os.pathsep + original)
    os.environ["RACE_DB"] = ""
    try:
        with worker(RED) as racing:
            racing.call("checkout_target", "target_changed")
        # Simulate a replacement claim with identical public room fields.
        os.environ["RACE_DB"] = str(database)
        secrets.append("replacement")
        with worker(RED) as racing:
            racing.call("checkout_target", "session_changed")
    finally:
        os.environ["PATH"] = original
        del os.environ["RACE_DB"]
    assert run("git", "-C", path, "rev-parse", "HEAD") == common
    with worker(RED) as red:
        assert red.call("checkout_target") == reviewed


def exercise():
    for args in ([SERVER], [SERVER, "--pool", "pool", "--repo", "backend", "--session", RED], launch(""), launch(RED, repo="wrong"),
                 launch(RED) + ["--session", BLUE], launch(RED, True) + ["extra"]):
        p = sp.run(args, input=b"", capture_output=True, timeout=10)
        assert p.returncode == 2 and not p.stdout and p.stderr.strip() == b"Invalid worker binding."

    lifecycle()
    partial = json.dumps(dict(jsonrpc="2.0", id=1, method="tools/call",
                              params=dict(name="book_room"))).encode()
    for data in [partial, b" " * 65536 + partial + b"\n"]:
        p = sp.run(launch(RED, True), input=data, capture_output=True, timeout=10)
        assert p.returncode == 1 and not p.stdout and p.stderr.strip() == b"Incomplete frame."

    with worker(RED) as red:
        red.call("current_room", "no_session")
        for name in WRITE:
            assert red.request("tools/call", dict(name=name))["error"]["code"] == -32602

    # Lose the first response after sending the request. EOF must still
    # complete the call. Reconnect and repeat without allocating a new room.
    with worker(RED, True) as red:
        red.send(dict(jsonrpc="2.0", id="lost", method="tools/call", params=dict(name="book_room")))
        red.p.stdin.close()
        assert red.p.wait(timeout=10) == 0
        assert red.p.stdout.readline()
    first = db.execute("SELECT reservation_id FROM leases").fetchone()
    assert first
    before = snapshot()
    with connection(RED, True) as reconnect:
        gated(reconnect)
        reconnect.request("initialize", INIT)
        gated(reconnect)
    assert snapshot() == before
    with worker(RED, True) as red, worker(BLUE, True) as blue:
        assert red.call("book_room") == {"state": "claimed"}
        assert db.execute("SELECT reservation_id FROM leases").fetchall() == [first]
        blue.call("book_room")
        secrets.extend(x for row in db.execute("SELECT token,reservation_id FROM leases") for x in row)
        for path, color in zip(rooms, ["red", "blue"]):
            run("git", "-C", path, "switch", "-qc", "topic/" + color)
            run("git", "-C", path, "commit", "-qm", color, "--allow-empty")
        before = snapshot()
        for client, path, color in zip([red, blue], rooms, ["red", "blue"]):
            status = dict(checkout=path.name, state="claimed", branch="topic/" + color)
            assert client.call("current_room") == dict(status, path=str(path), repository="backend", base="main")
            assert client.call("pool_status") == status
            assert client.call("pool_maintenance") == dict(checkout=path.name, reason="reserved", candidates=[])
        assert snapshot() == before
    targets()
    with worker(RED, True) as red, worker(BLUE, True) as blue:
        before = snapshot()
        for token in [42, "progress", 1.5]:
            meta = {"progressToken": token, "example.org/context": {"session": BLUE}, "session": BLUE}
            result = red.request("tools/call", dict(name="current_room", arguments={}, _meta=meta))["result"]
            assert result["structuredContent"]["path"] == str(rooms[0])
        for meta in [None, [], {"progressToken": True}, {"progressToken": {}}]:
            assert red.request("tools/call", dict(name="leave_room", _meta=meta))["error"]["code"] == -32602
        assert red.request("tools/call", dict(name="leave_room", arguments={"_meta": {}}))["error"]["code"] == -32602
        for name in READ | WRITE:
            for key in ["session", "pool", "repo", "owner", "token", "task", "checkout", "path", "branch", "head", "repository"]:
                for params in [dict(name=name, arguments={key: BLUE}), {"name": name, key: BLUE}]:
                    assert red.request("tools/call", params)["error"]["code"] == -32602
        red.p.stdin.write(b'{"jsonrpc":"2.0","id":0,"method":"tools/call","params":'
                          b'{"name":"leave_room","arguments":{},"arguments":{"session":"peer"}}}\n')
        assert red.receive()["error"]["code"] == -32602
        red.send(dict(jsonrpc="2.0", method="tools/call", params=dict(name="leave_room")))
        assert red.request("tools/call", {"name": BLUE})["error"]["code"] == -32602
        assert red.request(BLUE, {})["error"]["code"] == -32601
        red.p.stdin.write(b'{bad\n')
        assert red.receive()["error"]["code"] == -32700
        assert snapshot() == before

        pool_id = db.execute("SELECT id FROM settings").fetchone()[0]
        with db:
            db.execute("UPDATE settings SET id='replacement'")
        for name in READ | WRITE:
            red.call(name, "operation_failed")
        with db:
            db.execute("UPDATE settings SET id=?", (pool_id,))
            db.execute("UPDATE leases SET updated_at=1 WHERE owner=?", (RED,))
        for name in READ:
            red.call(name, "session_stale")
        assert red.call("resume_room") == {"state": "claimed"}
        assert red.call("current_room")["path"] == str(rooms[0])
        with db:
            db.executescript("""
                ALTER TABLE sessions RENAME TO original;
                CREATE TABLE sessions AS SELECT * FROM original;
            """)
            db.execute("INSERT INTO sessions SELECT * FROM original WHERE session=?", (RED,))
        for name in READ | WRITE:
            red.call(name, "session_ambiguous")
        with db:
            db.executescript("DELETE FROM sessions; INSERT INTO sessions SELECT * FROM original;")
            db.execute("UPDATE sessions SET token='invalid' WHERE session=?", (RED,))
        red.call("current_room", "session_changed")
        with db:
            db.executescript("DROP TABLE sessions; ALTER TABLE original RENAME TO sessions;")
        dirty = rooms[0] / "private-file"
        dirty.write_text("preserve")
        red.call("leave_room", "release_blocked")
        red.call("current_room", "session_pending")
        red.call("checkout_target", "session_pending")
        assert dirty.read_text() == "preserve"
        assert blue.call("current_room")["path"] == str(rooms[1])
        dirty.unlink()
        assert blue.call("leave_room") == {"state": "free"}
    with worker(RED, True) as red:
        red.call("current_room", "session_pending")
        red.call("checkout_target", "session_pending")
        assert db.execute("SELECT state,operation FROM leases").fetchall() == [("blocked", "release")]
        run(CLI, "--pool", pool, "retry", "--session", RED)
        red.call("current_room", "no_session")
        red.call("checkout_target", "no_session")
        assert not db.execute("SELECT * FROM leases").fetchall()


with tempfile.TemporaryDirectory(prefix="git inn mcp ") as tmp:
    root = Path(tmp).resolve()
    pool = root / "pool"
    rooms = [pool / "repo-0", pool / "repo-1"]
    secrets = [RED, BLUE, TASK, "SECRET", "private-file", "server.git"]
    for key in list(os.environ):
        if key.startswith("GIT_"):
            del os.environ[key]
    os.environ.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1",
        GIT_ALLOW_PROTOCOL="file", GIT_TERMINAL_PROMPT="0", GIT_AUTHOR_NAME="Fixture",
        GIT_AUTHOR_EMAIL="fixture@example.invalid", GIT_COMMITTER_NAME="Fixture",
        GIT_COMMITTER_EMAIL="fixture@example.invalid", CODEX_THREAD_ID=BLUE,
        REPO_POOL_OWNER=BLUE, REPO_POOL=str(pool))
    os.chdir(root)
    run("git", "init", "-qb", "main", "seed")
    run("git", "-C", "seed", "commit", "-qm", "seed", "--allow-empty")
    run("git", "clone", "-q", "--bare", "seed", "server.git")
    run(CLI, "--pool", pool, "setup", root / "server.git", "--repo", "backend", "--rooms", "2")
    db = sqlite3.connect(pool / ".repo-pool-bend/pool.db")
    try:
        exercise()
    finally:
        db.close()
print("PASS isolated MCP workers, read-only lookup, session actions and explicit recovery")
