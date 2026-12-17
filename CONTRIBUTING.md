# Contributing to The Git Inn

Check the [current plan](PLAN.md) and work on a branch from `main`. Keep
application logic in Bend. The [architecture guide](docs/architecture.md)
explains which decisions belong in the pure model and where to test Git,
SQLite and process behavior.

## Build locally

Follow [Build from source](docs/installation.md#build-from-source) for the
Linux prerequisites. From the repository root, try the source launcher
and the native executable without installing anything.

```sh
./git-inn --help
make build
./bin/git-inn --version --details
```

The launcher and Make prefer `.tools/bin/bend` over `bend` on PATH. Use
`bend guide` with the same compiler for language help. Native builds need
Clang 14 or newer and C development files. Source watch mode also needs
C development files for its signal handler.

On a shared machine, coordinate builds across clones. A single native
build can use several GiB of RAM. Build one revision at a time. Workers
testing the same revision can use a copy of the compiled binary in separate
disposable pools. Check `--version --details` before reusing a build.

Keep direct package imports pinned by content hash. Bend also resolves
versioned transitive imports. The first build needs network access. Preserve
`~/.bend/lib` for offline builds with the same dependencies and compiler.
After a dependency change, run [the cold and offline build check](tests/dependencies.sh)
with `bash tests/dependencies.sh HEAD`. It tests a **committed archive** in
a temporary home and needs GNU time and Linux user and network namespaces.

### Try a change

Run `./git-inn help book` or `make check-instructions` again after an edit.
With Python 3 available, the launcher builds JavaScript on demand and
starts a fresh Bun process for every command. Simultaneous callers share
one build in the checkout. The installed binary is independent of this cache.

The launcher checks file names and contents under `src/`, the compiler
and its bundled library, the build script and the local Bend package store
(`BEND_LIB` or `~/.bend/lib`). Even a change to an unrelated cached package
can trigger a rebuild. A failed build prints diagnostics and stops. Fix
the error and repeat the command.

Each distinct build has its own file in the ignored `bin/source-cache/`.
To reclaim space, remove that directory while the launcher is idle.
If Python or caching is unavailable, the launcher runs Bend directly.
To bypass the cache for diagnosis, run
`.tools/bin/bend src/main.bend -- --help` (or use `bend` on PATH).
Run `make check-source-cache` to test rebuilds, concurrent starts and failures.

## Test a change

Use disposable pools, independent clones, local remotes and temporary
installation prefixes. The integration suites create their own fixtures.
Add a regression test for behavior changes and exercise both launchers.

```sh
make test verify demo mutation property-mutation
make integration-native
make integration
```

### Model and proofs

- `make test` runs the Bend proof files, model and session scenarios,
  cleanup checks and [generated histories](tests/properties.bend).
  `make demo` simulates a failed fetch and recovery in memory.
- `make verify` runs the scenarios and histories and requests a BendTT
  verdict for each proof file. Supply `.tools/bin/bendtt` or set `BENDTT`
  to the kernel executable. The CI setup below builds it.
- `make mutation` requires BendTT to reject two changes in temporary copies,
  at `phase_roundtrip` and `binding_lifetime`. `make property-mutation`
  checks that the generator detects a lost binding and can replay the failure.

Run `make properties` for just the 192 histories. Each seed (42, 731, 2026)
drives 64 trials of 32 operations on one room and session slot. On failure,
copy the printed replay command. It runs the reduced sequence directly.
For example, this sequence should retain the binding after a failed return.

```sh
make replay-properties STEPS='book finish leave fail'
```

If you change generation or trial order, review the expected diagnostic in
[the mutation fixture](tests/property-mutation.sh).

### Integration and packaging

Install Bash, `sha256sum`, jq, the SQLite CLI and Python 3. Interruption
tests need util-linux `setpriv --pdeathsig` and permission to adopt orphaned
test processes. Native integration includes a [staged install](tests/install.sh).
To narrow a run, use
`make list-suites` and select a suite, for example `make check-sync` or
`make check-sync CLI=./bin/git-inn` after building.

| Change | Additional checks |
| --- | --- |
| Documentation | Run `make check-docs` to check links, command examples and the README walkthrough in two session environments. |
| Commands and help | Update the [command catalog](src/cli/catalog.bend). Run `make check-cli` and `make check-completions CLI=./bin/git-inn` after building. Shell tests need Git's Bash completion (override with `GIT_COMPLETION`), Zsh with standard functions, Fish 3.5+ and util-linux `script`. |
| Build or distribution | Run `make check-version check-package` in a clean checkout. See the [release checklist](docs/releases.md) for publication and asset verification. |
| Host access | Run `make sandbox` with Bubblewrap and unprivileged user namespaces. See the [sandbox trial](docs/integrations/sandbox.md). |
| Optional experiments | `make check-cli-probe check-mcp` tests generated help and completion and two isolated MCP workers. Neither prototype ships with the CLI. |

For a manual end-to-end check, follow the [two-worker pilot](docs/pilot.md).
With the original .NET Repo Pool CLI, `make compare REFERENCE_CLI=/path/to/repo-pool`
also compares shared outcomes in separate pools. The regular suites need no .NET runtime.

### Documentation checks

[The documentation test](tests/docs.py) checks tracked Markdown links and
heading anchors. It reads command names and options from `git inn help commands`
for current guides and the release notes matching `VERSION`. Plans, archives
and older releases keep their original commands. For a deliberately invalid
or historical example in a current guide, put `<!-- docs:skip -->` immediately
before that one code span or fence.

Keep the README's `quickstart` markers with their shell examples. The test
executes those blocks with the built binary, a temporary home and a local
remote. It substitutes the URL and the actual booked path, makes a sample
commit and checks the return. One run sets a named session, the other uses
a Codex thread ID. The release workflow repeats both with the package.

## Reproduce Linux CI

[Linux checks](.github/workflows/ci.yml) runs on pull requests into `main`
and pushes to `main`. Start in a fresh, disposable Ubuntu 24.04 x86-64
checkout with the [Linux action's packages](.github/actions/linux/action.yml).
The [setup script](scripts/ci-tools.sh) creates a new tools directory,
verifies downloads of Bend 2.0.41, SQLite 3.50.4 and Lean 4.34.0, then
builds the SQLite CLI, shared library and BendTT kernel.

```sh
bash scripts/ci-tools.sh .tools proofs
export PATH="$PWD/.tools/bin:$PATH"
export BEND_LIBSQLITE="$PWD/.tools/libsqlite3.so.0"
```

Run the relevant jobs below. For proofs alone, use `kernel-only` instead
of `proofs` during setup and skip the SQLite export. For runtime jobs
alone, use `runtime` to skip Lean.

```sh
bash scripts/ci.sh proofs
bash scripts/ci.sh identity
bash scripts/ci.sh archive
bash scripts/ci.sh native-build
bash scripts/ci.sh native
bash scripts/ci.sh experiments
bash scripts/ci.sh source 0 4
bash scripts/ci.sh source 1 4
bash scripts/ci.sh source 2 4
bash scripts/ci.sh source 3 4
```

- Run `native-build` before `native` or `experiments`. Both verify the
  packaged executable's identity. Native tests race eight simultaneous
  claims and build a JavaScript reference for the view comparison.
- Each source shard emits JavaScript once and runs a fresh Bun process per
  invocation. The eight claims run in pairs. Use `bash scripts/ci.sh source 0 1`
  for all suites in one shard. The identity job exercises the ordinary
  source launcher in a checkout and an archive, compares help with a
  direct Bend run and checks cache behavior with a stand-in compiler.
- Register new integration suites in `SUITES` in the [Makefile](Makefile).
  The proofs job [checks partitioning and failure propagation](tests/ci-shard.sh).
  Aim for under a minute per regular job, preferably under 30 seconds.

CI uses unoptimized native builds. Use a fresh default build for installation
or release. Before opening a pull request against `main`, review the diff,
run `git diff --check` and verify changed links and examples. Include the
tested revision and results in the pull request.
