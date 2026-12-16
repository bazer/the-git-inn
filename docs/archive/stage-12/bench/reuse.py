"""Serial trial only. Use in a disposable tree with a fixed compiler and package cache."""

import hashlib
from pathlib import Path
import subprocess
import sys


target = Path("bin/source.js")
stamp = Path("bin/source.key")
sources = sorted(Path("src").rglob("*.bend"))
key = hashlib.sha256()
for path in sources:
    key.update(str(path).encode() + b"\0" + hashlib.sha256(path.read_bytes()).digest())

if not (stamp.exists() and target.exists() and stamp.read_text() == key.hexdigest()):
    print("BUILD", flush=True)
    subprocess.run(["bend", "src/main.bend", "-o", "bin/next.js"], check=True)
    stamp.unlink(missing_ok=True)
    Path("bin/next.js").replace(target)
    stamp.write_text(key.hexdigest())
else:
    print("REUSE", flush=True)

sys.exit(subprocess.run(sys.argv[1:]).returncode)
