"""Compare exit status and both output streams from the seven builds in the study."""

import os
from pathlib import Path
import re
import subprocess


root = Path.cwd()
topics = re.findall(r'Entry\{"([^"]+)"', Path("base/src/cli/catalog.bend").read_text())
cases = [
    ["--help"], ["-h"], ["help"], ["help", "commands"], ["help", "x"], ["boook"],
    ["status", "--typo"], ["pool", "fake"], ["maintenance", "typo"], ["help", "pool", "zzz"],
    ["--version"], ["--version", "--details"],
]
for name in topics:
    words = name.split()
    cases.extend([["help"] + words, words + ["--help"], words + ["--bogus"]])


def invoke(tree, exe, args):
    env = dict(os.environ, REPO_POOL=str(root / "nonexistent-pool"), GIT_INN_SESSION="parity", LC_ALL="C")
    proc = subprocess.run([root / tree / exe, *args], capture_output=True, env=env)
    if proc.returncode not in (0, 2, 4):
        raise SystemExit(f"Unexpected exit {proc.returncode} for {tree} {exe} {args}")
    return proc.returncode, proc.stdout, proc.stderr


if len(cases) != 72:
    raise SystemExit("Expected the v0.8.0 catalog")
for args in cases:
    primary = invoke("base", "bin/git-inn", args)
    for tree in ("base", "tags", "focus", "catalog"):
        binaries = ["tests/git-inn"]
        if tree in ("tags", "focus"):
            binaries.append("bin/git-inn")
        for exe in binaries:
            if invoke(tree, exe, args) != primary:
                raise SystemExit(f"Mismatch for {tree} {exe} {args}")
print("PASS 72 command lines across seven builds")
