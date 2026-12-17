"""Exercise the development launcher without installing Bend or compiling the CLI."""

from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parents[1]
ARGS = ["help", "book", "", "two words", "*", "--", "-x"]
BEND = r'''#!/usr/bin/env python3
import json, os, signal, sys, time
from pathlib import Path

home = Path.home()
if sys.argv[1:] == ["version"]:
    print("bend 2.0.41")
    sys.exit()

if os.getenv("BUN_BE_BUN") == "1":
    assert sys.argv[1] == "--no-env-file"
    path = Path(sys.argv[2]).resolve()
    assert path.suffix == ".js" and home / "project space/bin" in path.parents
    args = sys.argv[3:]
else:
    path = Path(sys.argv[1]).resolve()
    assert path.name == "main.bend"
    if sys.argv[2] == "-o":
        with (home / "builds").open("a") as log:
            print("build", file=log)
        source = path.read_text()
        if source == "edit during build":
            (home / "project space/src/main.bend").write_text("latest")
        if source == "undo" and not (home / "undone").exists():
            path.write_text("transient")
            source = path.read_text()
            path.write_text("undo")
            (home / "undone").touch()
        output = Path(sys.argv[3])
        output.write_text("partial")
        if source == "broken":
            sys.exit("type error")
        if source == "empty":
            output.write_text("")
            sys.exit()
        if source == "interrupted":
            os.kill(os.getpid(), signal.SIGTERM)
        time.sleep(0.05)  # Give competing callers a chance to see partial output.
        output.write_text(source)
        print("compiler output")
        print("compiler warning", file=sys.stderr)
        sys.exit()
    assert sys.argv[2] == "--"
    assert (home / "project space/bin").is_file(), "unexpected direct run"
    args = sys.argv[3:]

print(json.dumps([path.read_text(), os.getcwd(), args, os.environ["MARKER"]]))
sys.exit(int(os.environ["STATUS"]))
'''


def replace(path, text):
    before = path.stat()
    path.write_text(text)
    os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns))


def check(home):
    project = home / "project space"
    caller = home / "caller space"
    caller.mkdir()
    shutil.copytree(ROOT / "scripts", project / "scripts")
    (project / "tests").mkdir()
    for name in ("git-inn", "tests/git-inn", "VERSION"):
        shutil.copy2(ROOT / name, project / name)
    bend = project / ".tools/bin/bend"
    bend.parent.mkdir(parents=True)
    bend.write_text(BEND)
    bend.chmod(0o755)
    base = project / ".tools/bend2/base.bend"
    base.parent.mkdir()
    base.write_text("original")
    main = project / "src/main.bend"
    main.parent.mkdir()
    main.write_text("first")
    cache = project / "bin"

    library = home / "packages"

    def run(status=0):
        env = dict(PATH=os.environ["PATH"], HOME=str(home), MARKER="cli", STATUS=str(status),
                   BEND_LIB=str(library))
        return subprocess.run([project / "git-inn", *ARGS], cwd=caller, env=env,
                              capture_output=True, text=True, timeout=20)

    def expect(source, status=0):
        result = run(status)
        assert result.returncode == status and not result.stderr, result
        assert json.loads(result.stdout) == [source, str(caller), ARGS, "cli"], result

    def builds(count):
        log = home / "builds"
        actual = len(log.read_text().splitlines()) if log.exists() else 0
        assert actual == count, (actual, count)

    cache.touch()  # A non-directory blocks cache creation even when running as root.
    expect("first", 17)
    builds(0)
    cache.unlink()

    with ThreadPoolExecutor(max_workers=4) as workers:
        for _ in range(2):  # Cold race, then warm repeat.
            list(workers.map(expect, ["first"] * 4, range(4)))
            builds(1)

    replace(main, "other")
    expect("other")
    builds(2)
    extra = main.with_name("extra.bend")
    extra.write_text("helper")
    expect("other")
    builds(3)
    renamed = extra.rename(main.with_name("renamed.bend"))
    expect("other")
    builds(4)
    replace(bend, BEND.replace("compiler warning", "compiler message"))
    expect("other")
    builds(5)
    renamed.unlink()
    expect("other")
    builds(6)
    shutil.rmtree(cache)
    expect("other")
    builds(7)

    main.write_text("broken")
    failure = run()
    assert failure.returncode and not failure.stdout and "type error" in failure.stderr, failure
    builds(8)
    main.write_text("fixed")
    expect("fixed")
    builds(9)

    main.write_text("edit during build")
    expect("latest")
    expect("latest")
    builds(11)

    # Changes outside src/ also affect the generated program.
    package = library / ("0x" + "0" * 32)
    alias = library / "names/example@1.0.0.0"
    dependencies = (package / "dep.bend", package / "effs/run.js", alias)
    for path in dependencies:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("original")
    expect("latest")
    builds(12)
    for count, path in enumerate((base, *dependencies), 13):
        replace(path, "modified")
        expect("latest")
        builds(count)

    main.write_text("interrupted")
    for _ in range(2):
        failure = run()
        assert failure.returncode and not failure.stdout, failure
    builds(18)
    main.write_text("repaired")
    expect("repaired")
    builds(19)

    main.write_text("undo")
    expect("undo")
    expect("undo")
    builds(21)
    main.write_text("empty")
    failure = run()
    assert failure.returncode and not failure.stdout and "no JavaScript" in failure.stderr, failure
    builds(22)


if __name__ == "__main__":
    with TemporaryDirectory() as directory:
        check(Path(directory).resolve())
    print("PASS source reuse, concurrent edits, dependencies, interruption and direct fallback")
