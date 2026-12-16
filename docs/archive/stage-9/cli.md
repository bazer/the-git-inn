# Stage 9B — CLI evaluation

> Archived for [Stage 9](https://github.com/bazer/the-git-inn/tree/2475ea2214f0f674fb14dd01ba547b470a4f319c). See the [current guides](../../README.md) for usage.

Keep the 0.6.0 parser and help for both commands. The
[experimental definition](../../../experiments/cli/main.bend) generates useful help,
suggestions and shell completions, but changes which inputs are accepted.
For example, a second session name can silently select a different owner.
Both commands also inherit the changed handling of duplicate global flags.
A compatibility shim would have to scan the original arguments before the
library discards duplicates. The existing parser already does that work.

## Run the experiment

From the repository root with the usual build tools, Bash, Git's Bash
completion and util-linux `script`:

```sh
make check-cli-probe
bin/cli-probe book --help
bin/cli-probe repo set-sync --help
bin/cli-probe boook
bin/cli-probe book task --sesion example
bin/cli-probe --pool example repo set-sync demo on-claim --dry-run
```

The probe imports only the pure module of
[cli 0.3.1.0](https://github.com/viridale/bend-cli)
(`0x5f5555443d1284553a2fd7c638a3b40a/cli.bend`). It has no Git or SQLite
dependency. Success reports the command or the source of the session name,
never a reservation. The prototype's help uses the name `git-inn`.
Errors exit 2 on stderr. The library's standard messages can quote offending
input, so the probe renders only fixed text and suggestions drawn from the
definition. For example, `boook` suggests `book` and `--sesion` suggests
`--session`. The real application keeps its JSON diagnostics and terminal
rendering. The separate Stage 9E executable needs no command here.

## Completion

Try in a disposable Bash shell. Set `GIT_COMPLETION` if Git's script is
elsewhere. Load Git's own completion first.

```bash
source "${GIT_COMPLETION:-/usr/share/bash-completion/completions/git}"
source <(bash experiments/cli/bash.sh)
```

Type `git-inn bo` or `git inn repo set` and press Tab. The expected results
are `book` and `set-sync`. After `repo set-sync demo on`, Tab gives
`on-claim`. The generated Bash function and Git's extension hook are both
named `_git_inn`. The [adapter](../../../experiments/cli/bash.sh) renames the
generator's functions and passes the words starting at `inn` to the direct
handler. It disables Git's filename fallback for free text. No executable
runs at Tab time to discover pools, repositories, sessions or tokens.
This is a partial vocabulary for evaluation, including the probe's own
`completions` command. It is not installed.

[Tests](../../../tests/cli-probe.sh) exercise the registered functions and real
Readline Tab input through a pseudo-terminal outside any pool (Bash 5.3.20,
Git 2.56.1). They check empty private-value completions and synthetic secrets.
`bin/cli-probe completions zsh` emits a `#compdef git-inn` script and
`completions fish` registers `complete -c git-inn`. Neither supplies a
two-word Git adapter. In Zsh 5.9, Tab completed `book`, `repo set-sync`
and `on-claim` after loading `compinit` and sourcing the generated script.
Fish 4.8.1 returned the same candidates and `--session` with `complete -C`.
The probe checks Zsh syntax and Fish candidates when those shells are
available. Git itself routes `git inn --help` to its manual
viewer (verified with a stub that received `git-inn`). Use `git inn -h`
or `git-inn --help` for the executable's help.

## Compatibility and adoption

The runtime and launcher sources at 88831ef matched 0.6.0 (8df8a67).
The following differences are covered by the probe and
[launcher tests](../../../tests/cli.sh).

| Input | 0.6.0 and retained parser | Probe |
|---|---|---|
| Global options before, between or after command words | Accepted | Accepted |
| `--session a book task` | Accepted | Rejected outside book scope |
| `book task --session a --session b` or repeated `--json` | Usage error | Accepted |
| Missing session value or a following `--json` | Usage error | Usage error |
| `--session=a`, empty session value or blank task | Usage error | Accepted in book scope |
| Explicit session with CODEX_THREAD_ID set | Explicit wins | Explicit wins |
| `--token=--old=secret==` | Exact value on credential commands only | Unsupported on both prototype commands |

The [import suite](../../../tests/import.sh) exercises successful inline tokens,
empty and duplicate forms. The [terminal suite](../../../tests/output.sh) checks
text, redirected JSON, explicit JSON, stderr, status codes and redaction.
The [policy suite](../../../tests/set-sync.sh) covers nested command validation,
preview and upgrade. Run these and the schema regression with either launcher:

```sh
make build
make check-cli check-output check-import check-set-sync CLI=./bin/git-inn
make check-cli check-output check-import check-set-sync CLI=./git-inn
```

For a byte comparison with a separately built 0.6.0 binary, run
[cli-compare.sh](../../../tests/cli-compare.sh) in the same checkout:

```sh
bash tests/cli-compare.sh ./bin/git-inn /path/to/0.6.0/git-inn
bash tests/cli-compare.sh ./git-inn /path/to/0.6.0/git-inn
```

Booking JSON, terminal text, the redacted usage diagnostic and the policy
preview matched on both launchers. The comparison uses a repeated request
in one disposable pool to keep generated IDs and timestamps stable.

One deliberate fix applies to the shipped CLI. On a real schema 4 fixture,
0.6.0 committed the upgrade before rejecting `book task --token=VALUE`.
Ordinary commands now validate their arguments before calling
`Schema.ensure`. New ordinary commands must do likewise before using v5
tables. Import and set-sync retain their own transaction rules. Rejected
requests, including an invalid repository name for `instructions`, are
checked against the original version and complete SQL dump,
then a valid booking must upgrade to version 5. This guarantee concerns
invalid arguments, not operational failures after a valid request.

## Build cost

Single local builds with Bend 2.0.41, populated package cache and default
native flags. Times include compiler and linker, measured with GNU time.
Other jobs shared the machine. The probe is a standalone binary, so its
size is not an estimate of incremental linked size.

| Build | Wall seconds | Peak RSS (KiB) | Bytes |
|---|---:|---:|---:|
| Unchanged runtime, make build | 60.65 | 6,401,868 | 4,699,224 |
| Runtime with validation fix | 73.34 | 6,470,472 | 4,686,888 |
| Standalone probe | 16.45 | 1,215,588 | 1,644,128 |

The probe lives outside `src`. Normal builds, source launches, packaging
and installation do not import the experimental library.
