"""Offline checks for tracked Markdown and the installed Git subcommand."""
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
from urllib.parse import unquote, urlsplit
import uuid


def output(*args):
    return subprocess.check_output(args, text=True)


def anchors(prose):
    names = set()
    for title in re.findall(r"^#{1,6} +(.+)$", prose, re.M):
        title = re.sub(r"\[([^]]+)\]\([^)]+\)", r"\1", title)
        base = re.sub(r"[^\w -]", "", title.strip().lower()).replace(" ", "-")
        name = base
        i = 0
        while name in names:
            i += 1
            name = f"{base}-{i}"
        names.add(name)
    return names | set(re.findall(r'<a\s+(?:name|id)="([^"]+)"', prose))


def check_links(pages):
    prose = {p: re.sub(r"^```.*?^```[ \t]*$", "", body, flags=re.M | re.S)
             for p, body in pages.items()}
    headings = {p: anchors(body) for p, body in prose.items()}
    for path, body in prose.items():
        for link in re.findall(r"(?:\]\(|^\[[^]]+\]:\s*)<?([^\s)>]+)", body, re.M):
            url = urlsplit(link)
            if url.scheme or url.netloc:
                continue
            target = Path(os.path.normpath(path.parent / unquote(url.path))) if url.path else path
            if not target.exists() or (url.fragment and target in headings
                                       and unquote(url.fragment) not in headings[target]):
                yield f"{path}: broken link {link}"


def catalog(cli):
    # The index is rendered from src/cli/catalog.bend. Preserve the options
    # when a command has a second synopsis at the end of the index.
    commands = {}
    for line in output(cli, "help", "commands").splitlines():
        if re.match(r"^  \S", line):
            words = line.split()
            name = [words.pop(0)]
            if words and words[0].islower():
                name.append(words.pop(0))
            # Keep required literals such as "to" in "pool expand to N".
            literal = words[0] if words and words[0].islower() else None
            options, _ = commands.setdefault(tuple(name), (set(), literal))
        elif line.startswith("    --"):
            options.update(word for word in line.split() if word.startswith("--"))
    return commands


def validate(words, commands):
    if words == ["X.Y.Z"]:  # Version output shown in prose.
        return
    if words[:1] == ["--pool"]:
        words = words[2:]
    if words in (["-h"], ["--help"]):
        return
    if not words:
        raise ValueError("missing command")
    if words[0] == "help" and len(words) > 1:
        if tuple(words) not in commands and tuple(words[1:]) not in commands:
            raise ValueError("unknown help topic")
        return
    name = max((key for key in commands if tuple(words[:len(key)]) == key),
               key=len, default=())
    if not name:
        raise ValueError("unknown command")
    options, literal = commands[name]
    args = words[len(name):]
    if (args and not args[0].startswith("-") and
            any(key[:len(name)] == name and len(key) > len(name) for key in commands)):
        raise ValueError("unknown subcommand")
    if literal and args and not args[0].startswith("-") and args[0] != literal:
        raise ValueError(f"expected {literal}")
    for word in args:
        if word.startswith("-") and word not in options | {"--pool", "-h", "--help"}:
            raise ValueError(f"unknown option {word}")


def check_examples(pages, commands):
    for path, body in pages.items():
        if path == Path("PLAN.md") or str(path).startswith(("docs/archive/", "docs/releases/")):
            continue
        # A marker excuses only the next code span or fenced example.
        body = re.sub(r"<!-- docs:skip -->\s*(?:```.*?```|`[^`]*`)", "", body, flags=re.S)
        for block in re.finditer(r"^```([^\n]*)\n(.*?)^```|`([^`\n]+)`", body, re.M | re.S):
            lang, fence, inline = block.groups()
            if lang and lang.strip() not in ("sh", "bash", "shell", "console", "text"):
                continue
            for line in (inline or fence).replace("\\\n", " ").splitlines():
                pattern = r"(?:^|\$\(|\$ |&& |\| |-- )(?:\./(?:bin/)?)?git(?: inn|-inn)\s+([^|;&)>]+)"
                for match in re.finditer(pattern, line.strip()):
                    try:
                        validate(shlex.split(match[1], comments=True), commands)
                    except ValueError as exc:
                        yield f"{path}: {exc} in {line}"


def quickstart(readme, cli, revision):
    blocks = re.findall(r"^<!-- quickstart: (\w+) -->\s*^```sh\n(.*?)^```", readme, re.M | re.S)
    if [name for name, _ in blocks] != ["create", "session", "book", "work", "leave"]:
        sys.exit("Missing or out-of-order README quickstart blocks")
    create, session, book, work, leave = [code.strip() for _, code in blocks]
    source = "https://github.com/bazer/the-git-inn.git"
    example = "/work/team-pool/repo-0"
    if source not in create or example not in work:
        sys.exit("Update the quickstart URL or path substitution")
    for codex in (False, True):
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(HOME=tmp, PATH=f"{tmp}/.local/bin:{os.environ['PATH']}",
                       GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL="file", TERM="dumb")
            if codex:
                env["CODEX_THREAD_ID"] = str(uuid.uuid4())
            subprocess.run(["install", "-Dm755", cli, f"{tmp}/.local/bin/git-inn"], check=True)
            script = f"""
set -euo pipefail
git inn --version --details | grep -Fx 'commit {revision}'
git config --global user.name Reader
git config --global user.email reader@example.invalid
git init -qb main seed
git -C seed commit -qm initial --allow-empty
git clone -q --bare seed server.git
{create.replace(source, '"$HOME/server.git"')}
[[ $PWD == "$HOME/team-pool" ]]
{'' if codex else session}
booking=$(script -qec {shlex.quote(book)} /dev/null | tr -d '\\r')
room=$(tail -n1 <<<"$booking")
[[ $room == "$(git inn room --path)" ]]
[[ $room == "$PWD/"* && -d $room ]]
name=$(basename "$room")
grep -Fx "Booked $name (claimed)" <<<"$booking"
grep -Fx "$room" <<<"$booking"
{work.replace(example, '"$room"')}
[[ $PWD == "$room" && $(git branch --show-current) == fix-login ]]
git commit -qm login --allow-empty
tip=$(git rev-parse HEAD)
script -qec {shlex.quote(leave)} /dev/null | tr -d '\\r' | grep -Fx "Returned $name (free)"
[[ $(git rev-parse refs/heads/fix-login) == "$tip" ]]
git inn status --json | jq -e 'length == 3 and all(.status == "free")'
"""
            subprocess.run(["bash", "-c", script], cwd=tmp, env=env, check=True, timeout=30)


if __name__ == "__main__":
    cli = Path(sys.argv[1]).resolve()
    pages = {Path(p): Path(p).read_text() for p in output("git", "ls-files", "-z", "*.md").split("\0") if p}
    errors = [*check_links(pages), *check_examples(pages, catalog(cli))]
    if errors:
        sys.exit("\n".join(errors))
    quickstart(pages[Path("README.md")], cli, output("git", "rev-parse", "HEAD").strip())
