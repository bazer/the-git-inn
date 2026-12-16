"""Generate three experimental variants next to a fresh v0.8.0 archive named base/."""

from pathlib import Path
import re
import shutil


CATALOG = {"cli/catalog": "hint option heading brief"}
FOCUS = {
    "main": "dispatch execute",
    "cli/catalog": "brief",
    "cli/validate": "shape command help",
    "application/rooms": "public_mode",
    "terminal/zone": "validate",
}
TAGS = {
    **CATALOG,
    "application/recovery": "cause advice",
    "main": "booking dispatch execute",
    "cli/validate": "help command shape constraints",
    "application/config": "command",
    "terminal/display": "color",
    "terminal/watch": "move",
}
CASE = re.compile(r"^    case (.*):$", re.M)
LITERAL = re.compile(r'"[^"]+"')


def transform(block):
    """Only for the listed functions. Each literal is a scalar or a leading list item."""
    head, body = block.split("\n", 1)
    name, args, result = re.fullmatch(r"def (\w+)\((.*)\) -> (.+):", head).groups()
    types = args.split(", ")
    params = [arg.split(":")[0].lstrip("+") for arg in types]
    var = re.search(r"^  match (\w+)", body, re.M)[1]
    slot = params.index(var)
    cases = CASE.findall(body)
    keys = [LITERAL.findall(case) for case in cases]
    for case, literals in zip(cases, keys):
        if not case.startswith(" <> ".join(literals)) or '""' in literals:
            raise ValueError(f"Unexpected pattern in {name}: {case}")

    # Classify each word position separately. Missing words cannot match a key.
    prefix, declared, calls, tags = [], [], [], []
    patterns = [[] for _ in cases]
    for i in range(max(map(len, keys))):
        names = list(dict.fromkeys(row[i] for row in keys if len(row) > i))
        t = f"Bench{name.title()}{i}"
        other = t + "Other{}"
        choices = {k: t + "V" + str(j) + "{}" for j, k in enumerate(names)}
        prefix += [f"type {t} is Data:", "  " + other]
        prefix += ["  " + constructor for constructor in choices.values()]
        expression = other
        for key, constructor in reversed(choices.items()):
            expression = f"Bool.pick({t}, String.eq(word, {key}), {constructor},\n    {expression})"
        prefix += ["", f"def pick{t}(+word: String) -> {t}:", "  " + expression, ""]
        word = var
        if var == "words":
            word = f'Maybe.default(&2, String, List.get(&2, String, words, {i}n), "")'
        calls.append(f"pick{t}({word})")
        tags.append(f"test{i}")
        declared.append(f"test{i}: {t}")
        for out, seq in zip(patterns, keys):
            out.append(choices[seq[i]] if i < len(seq) else "_")

    # Retain row order, list shapes, variables, fallback values and branch bodies.
    body = body.replace("  match " + var, "  match " + " ".join(tags) + " " + var, 1)
    rows = iter(patterns)

    def replace(match):
        return "    case " + " ".join(next(rows)) + " " + LITERAL.sub("_", match[1]) + ":"

    body = CASE.sub(replace, body)
    if not types[slot].startswith("+"):
        head = head.replace(var + ": ", "+" + var + ": ", 1)
    signature = ", ".join(types[:slot] + declared + types[slot:])
    actuals = ", ".join(params[:slot] + calls + params[slot:])
    prefix += [f"def {name}_by_tag({signature}) -> {result}:", body, "",
               head, f"  {name}_by_tag({actuals})"]
    return "\n".join(prefix), sum(bool(row) for row in keys)


def make(target, groups, expected):
    shutil.copytree("base", target, symlinks=True, ignore=shutil.ignore_patterns("bin", ".git"))
    (Path(target) / "bin").mkdir()
    total = 0
    for module, functions in groups.items():
        path = Path(target, "src", module + ".bend")
        text = path.read_text()
        for name in functions.split():
            block = re.search(r"(?ms)^def " + name + r"\(.*?(?=\n\n|\Z)", text)
            change, count = transform(block[0])
            total += count
            text = text[:block.start()] + change + text[block.end():]
        path.write_text(text)
    if total != expected:
        raise ValueError(f"Expected {expected} changed cases in {target}, found {total}")
    print(f"{target}: {total} cases")


if __name__ == "__main__":
    if Path("base/VERSION").read_text().strip() != "0.8.0":
        raise SystemExit("Use the v0.8.0 archive")
    make("catalog", CATALOG, 53)
    make("focus", FOCUS, 20)
    make("tags", TAGS, 113)
