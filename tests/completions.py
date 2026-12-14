"""Cross-check the static shell vocabulary against production help and parser."""
import re
import subprocess
import sys
from pathlib import Path

root = Path(sys.argv[1])
helper = root / "completions/candidates.bash"


def candidates(*words):
    data = b"".join(word.encode() + b"\0" for word in words)
    return set(subprocess.check_output(["/bin/bash", "-p", helper], input=data).decode().splitlines())


def positional(*words):
    return {word for word in candidates(*words) if not word.startswith("-")}


def options(text):
    return set(re.findall(r"--[a-z][a-z-]*|-h\b", text))


parser = (root / "src/cli/args.bend").read_text()
for name, variable in [("flag", "flags"), ("takes_value", "values")]:
    body = parser.split(f"def {name}(", 1)[1].split("\ndef ", 1)[0]
    table = helper.read_text().split(f"{variable}='", 1)[1].split("'", 1)[0]
    assert set(table.split()) == options(body), name

help_text = Path("help").read_text()
commands = set(re.findall(r"^  ([a-z][-a-z]*)\b", help_text, flags=re.M))
commands.update(re.findall(r" \| ([a-z][-a-z]*)\b", help_text))
assert positional() == commands, positional() ^ commands
available = candidates() | candidates("doctor", "--sandbox") | candidates("status", "--watch") | candidates("status", "--json")
selection = ("demo", "refs/heads/topic", "a" * 40)
remove = ("maintenance", "remove")
available |= candidates(*remove, *selection)
assert options(help_text) <= available, options(help_text) - available
for group in ("repo", "checkout", "maintenance"):
    subcommands = set(re.findall(rf"(?:^  | \| ){group} ([a-z-]+)", help_text, flags=re.M))
    assert positional(group) == subcommands, group

assert candidates("maintenance") == {"remove", "--repo", "--pool", "--json"}
assert candidates("maintenance", "--repo", "private") == {"--pool", "--json"}
assert not candidates(*remove, "--repo", "private", *selection)
assert positional("--apply") == {"maintenance"}
assert positional("maintenance", "--dry-run") == {"remove"}
assert not candidates(*remove)
for prefix in (remove, (*remove, "other", "refs/heads/test", "b" * 64)):
    for count in (1, 2):
        assert not candidates(*prefix, *selection[:count])
    words = (*prefix, *selection)
    assert candidates(*words) == {"--pool", "--json", "--dry-run", "--apply"}
    for mode in ("--dry-run", "--apply"):
        assert candidates(*words, mode) == {"--pool", "--json"}
        assert candidates(*prefix, mode, *selection, "--json") == {"--pool"}
    assert not candidates(*words, "--dry-run", "--apply")

assert positional("--path") == {"room"}
assert not candidates("--path").intersection({"-h", "--help", "--version"})
assert not candidates("--path", "--version")
assert candidates("room") == {"--pool", "--repo", "--session", "--json", "--path"}
for mode in ("--path", "--json"):
    assert candidates("room", mode) == {"--pool", "--repo", "--session"}
assert not candidates("room", "--json", "--path")

policies = {"both", "none", "on-claim", "ff-only"}
assert positional("repo", "--pool", "a b", "set-sync", "demo") == policies
assert candidates("repo", "add", "demo", "--sync") == policies
assert candidates("setup", "--sync") == policies
assert candidates("history", "--color") == {"auto", "always", "never"}
assert candidates("recover", "demo", "--action") == {"claim", "release"}
assert candidates("--version") == {"--details"}
assert positional("--session", "private") == {"resume", "leave", "book", "retry", "room", "doctor"}
assert "--probe-remote" in candidates("doctor", "--sandbox")
assert "--interval" in candidates("status", "--watch")
assert "--show-tokens" in candidates("status", "--json")
assert "--prefer" in candidates("claim", "auto")
assert "--token" in candidates("claim", "demo")

for line, forbidden in [
    ("status --json", "--json --table --watch --interval"),
    ("history --watch", "--table --json --fast"),
    ("expand --table", "--json"),
    ("status --fast --json", "--show-tokens"),
    ("doctor", "--session --probe-remote"),
    ("instructions", "--json"),
    ("import file --dry-run", "--legacy-stopped"),
    ("claim auto", "--token"),
    ("claim demo", "--prefer"),
    ("--pool demo repo list", "--pool --sync"),
    ("book task --session private", "--session --owner --token"),
]:
    assert not candidates(*line.split()).intersection(forbidden.split()), line
for line in [
    "book --session", "heartbeat demo --token", "book --session=a", "book --token=private",
    "status --json --table", "history --watch --table", "import file --dry-run --legacy-stopped",
    "repo list --sync", "status --json --json", "book task extra", "repo set-sync demo invalid",
    "setup --sync invalid", "status --color sometimes", "recover demo --action resume",
]:
    assert not candidates(*line.split()), line
assert not candidates("setup", "--sync", "both on-claim")
