"""Build the development CLI once per set of inputs. Linux, with no third-party modules."""

import fcntl
import hashlib
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
MAIN = ROOT / "src/main.bend"
CACHE = ROOT / "bin/source-cache"


def fingerprint(compiler):
    # The binary is large. Its resolved path and inode change time also
    # distinguish two local builds reporting the same Bend version.
    binary = Path(compiler).resolve(strict=True)
    st = binary.stat()
    key = hashlib.sha256()
    key.update(os.fsencode(binary))
    key.update(str((st.st_dev, st.st_ino, st.st_ctime_ns, st.st_size)).encode())
    # Compare change times across the build as well. This catches a save
    # followed by an undo while Bend was reading different modules.
    stamps = []

    def include(path):
        stamps.append(path.stat().st_ctime_ns)
        key.update(os.fsencode(path) + b"\0")
        key.update(hashlib.sha256(path.read_bytes()).digest())

    def tree(folder):
        # Include file names as well as contents. Git can restore old mtimes.
        stamps.append(folder.stat().st_ctime_ns)
        for path in sorted(folder.iterdir()):
            if path.is_symlink():
                # Bend resolves imports relative to the real file.
                raise OSError("Untracked link")
            if path.is_dir():
                tree(path)
            elif path.suffix in (".bend", ".js", ".c"):
                include(path)

    include(Path(__file__))
    tree(ROOT / "src")
    # Bend resolves Base beside the real executable. Package imports can
    # refer to a hash or a version recorded under BEND_LIB/names. Include
    # the local store conservatively instead of duplicating Bend's resolver.
    tree(binary.parent.parent / "bend2")
    lib = Path(os.environ.get("BEND_LIB", Path.home() / ".bend/lib")).absolute()
    key.update(os.fsencode(lib) + b"\0" + os.fsencode(os.getenv("BEND_HUB", "")))
    if lib.is_dir():
        for package in sorted(lib.iterdir()):
            if package.name.startswith("0x") and package.is_dir():
                tree(package)
            elif package.name == "names":
                for alias in sorted(package.iterdir()):
                    include(alias)
    return key.hexdigest(), stamps


def build(compiler):
    CACHE.mkdir(mode=0o700, parents=True, exist_ok=True)
    # Lock only the lookup and publication. A long-running status --watch
    # must not block a build after an edit.
    lock = os.open(CACHE, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for _ in range(3):
            key, stamps = fingerprint(compiler)
            target = CACHE / (key + ".js")
            if not target.is_symlink() and target.is_file() and target.stat().st_size:
                return target
            with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
                output = Path(tmp) / "source.js"
                result = subprocess.run([compiler, MAIN, "-o", output],
                                        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT)
                if result.returncode:
                    sys.stderr.buffer.write(result.stdout)
                    raise SystemExit(result.returncode if result.returncode > 0 else 128 - result.returncode)
                if not output.is_file() or not output.stat().st_size:
                    raise SystemExit("Bend produced no JavaScript.")
                # The editor may have saved a file, or Bend may have fetched
                # a package. Never label that output with the old inputs.
                if fingerprint(compiler) == (key, stamps):
                    output.replace(target)
                    return target
    finally:
        os.close(lock)
    raise SystemExit("Bend inputs keep changing. Retry when the edits have settled.")


def run(compiler, args):
    try:
        script = build(shutil.which(compiler) or compiler)
    except OSError:
        # A read-only archive or a filesystem without flock can still run
        # directly from source. Compiler diagnostics above never take this path.
        os.execvp(compiler, [compiler, MAIN, "--", *args])
    os.environ["BUN_BE_BUN"] = "1"
    # Match direct Bend and the native client. The caller's .env may name
    # a different pool or session.
    os.execvp(compiler, [compiler, "--no-env-file", script, *args])


if __name__ == "__main__":
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    try:
        run(sys.argv[1], sys.argv[2:])
    except KeyboardInterrupt:
        raise SystemExit(130)
