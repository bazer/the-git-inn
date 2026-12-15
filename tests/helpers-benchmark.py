"""Measure native CLI latency and trace a separate iteration on Linux."""
from collections import Counter
import os
from pathlib import Path
import re
from statistics import median
import subprocess
import sys
import tempfile
import time

cli = Path(sys.argv[1]).resolve()
env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "REPO_POOL"))}
env.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL="file",
           CODEX_THREAD_ID="bench", GIT_AUTHOR_NAME="Fixture", GIT_AUTHOR_EMAIL="test@example.invalid",
           GIT_COMMITTER_NAME="Fixture", GIT_COMMITTER_EMAIL="test@example.invalid")


def run(*args):
    subprocess.run(args, check=True, env=env, stdout=subprocess.DEVNULL)


with tempfile.TemporaryDirectory() as root:
    os.chdir(root)
    run("git", "init", "-qb", "main", "seed")
    run("git", "-C", "seed", "commit", "-q", "--allow-empty", "-m", "initial")
    run("git", "clone", "-q", "--bare", "seed", "server.git")
    version = subprocess.check_output([cli, "--version"], env=env, text=True).strip()
    create = (("setup", "server.git", "--rooms", "1") if version == "git-inn 0.6.0"
              else ("pool", "create", "server.git", "1"))
    for args in [create, ("book", "measure"),
                 ("resume",), ("leave",), ("doctor", "--sandbox")]:
        samples = []
        for i in range(12):
            cmd = [cli, "--pool", f"pool-{i:02}", *args]
            if i == 11:
                run("strace", "-ff", "-qq", "-e", "trace=process", "-o", "trace", *cmd)
                trace = "".join(p.read_text() for p in Path(".").glob("trace.*"))
                for p in Path(".").glob("trace.*"):
                    p.unlink()
                children = re.findall(r"^(?!.*CLONE_THREAD)(?:clone3?|[v]?fork)(?:\(| resumed>).* = (\d+)$", trace, re.M)
                tools = Counter(Path(p).name for p in re.findall(r'execve\("([^"]+)".* = 0$', trace, re.M))
                label = "pool create" if args[0] == "pool" else args[0]
                print(label, round(median(samples), 2), "ms", len(children), "children", dict(tools))
            else:
                start = time.monotonic()
                run(*cmd)
                if i:
                    samples.append((time.monotonic() - start) * 1000)
