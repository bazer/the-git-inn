# The Git Inn — Stage 13 plan

Make it faster to try a change to the CLI. Reduce the cost of compiling
eight Bend functions, then reuse generated JavaScript when the inputs have
not changed. Keep the installed CLI, pool format and release process unchanged.

Both changes are implemented. See the [measurements](docs/archive/stage-13/builds.md)
and the [development workflow](CONTRIBUTING.md#try-a-change).

## Starting point

The [build study](docs/archive/stage-12/bench/README.md) compared
[0.8.0](docs/releases/v0.8.0.md) with experimental rewrites on Bend 2.0.41.
Eight functions accounted for 83% of the nodes counted in the compiler's
lowered function bodies. The focused experiment changed 20 string pattern
rows in those functions.

| Measurement | 0.8.0 | Focused experiment |
| --- | ---: | ---: |
| Clean native build | 67.0 s | 42.6 s |
| Peak process memory during that build | 7.84 GiB | 2.79 GiB |
| Generate JavaScript | 13.63 s | 4.81 s |
| Run `--help` directly from Bend source | 13.81 s | 4.81 s |

Use these results as a guide. Compare both revisions on the same machine
before drawing conclusions. The prebuilt native binaries both ran the
instructions test in about 0.36 s.

## 13A — Simplify the eight expensive matches

Start with `brief`. Rewriting its three string cases alone reduced the
isolated catalog check from 3.47 s to 0.97 s. Measure after each group
so we can see which changes help and review them independently.

| Module | Functions | Behavior to preserve |
| --- | --- | --- |
| [Help catalog](src/cli/catalog.bend) | `brief` | Short help, examples and omitted subcommands |
| [Validation](src/cli/validate.bend) | `help`, `command`, `shape` | Nested commands, contextual help, operand counts and diagnostics |
| [Entry point](src/main.bend) | `dispatch`, `execute` | Command routing, fallbacks and precedence of help and version flags |
| [Room settings](src/application/rooms.bend) | `public_mode` | Map stored `on-claim` and `ff-only` to `on-book` and `both`, passing other values through |
| [Time zones](src/terminal/zone.bend) | `validate` | Accept UTC directly and validate other names against local zone data |

Write the changes by hand in Bend. Use direct string comparisons for
simple choices. Where several branches inspect the same word, consider a
small named type and match on its constructors. Keep list shapes, branch
order and the existing command catalog. Leave the experimental generator
in the archive.

Compare stdout, stderr and exit status with the original for the
[72 command lines](docs/archive/stage-12/bench/parity.py), accounting for
the expected commit in `--version --details`. Add regression cases for
fallbacks and side effects that help and validation tests cannot cover.
Keep changes that improve build time or memory use while remaining easy
to read. Check for regressions in the prebuilt clients.

## 13B — Reuse generated JavaScript during development

A developer should be able to repeat `./git-inn help book` or
`make check-instructions` without a manual build or a cache flag.
After an edit the next command must use the new source. In the focused
[reuse trial](docs/archive/stage-12/bench/README.md#a-shorter-test-loop),
building and running the instructions test took 6.60 s, repeating it
took 1.85 s and a warm `help book` took 77 ms.

- Build on demand in an ignored directory private to the checkout.
  Reuse the [existing Bun launcher](tests/git-inn) where practical.
  Start a fresh process for every invocation and preserve arguments,
  the caller's directory, environment, terminal signals and exit status.
  Keep build messages off CLI output on success.
- Check source paths and contents, resolved dependencies, compiler
  identity and build options. Handle added, deleted and renamed files,
  branch switches and edits with unchanged timestamps. Keep
  [version details](scripts/identity.sh) accurate in checkouts and archives.
- Serialize competing builds in the same checkout. Publish a complete
  artifact atomically and recheck inputs if they change during compilation.
  A failed or interrupted build must never run stale code. If reuse is
  unavailable, keep a direct source path for read-only trees and diagnosis.
- Test a cold start, a warm repeat, an edit visible in help, a type error
  and a repair. Count JavaScript builds. Concurrent callers with identical
  inputs should trigger one cold build and zero rebuilds on a warm repeat.
  Also test missing output and a changed toolchain. Document the workflow
  in [Contributing](CONTRIBUTING.md).

Keep an independent uncached source check and the existing
[CI](scripts/ci.sh) comparisons with generated JS and native builds.
Leave BendTT verification and native packaging independent of this cache.

## Verification for each change

Review each substage, fix findings and rerun the relevant checks. Record
the tested revisions and results in the PR. Use disposable pools, local
remotes and temporary installation prefixes. Exercise the full integration
suite with both native and generated JS clients.

Repeat the [measurements](docs/archive/stage-12/bench/README.md#method-and-reproduction)
with the same compiler, package inputs and optimization settings. Run
large builds one at a time. Report the median of at least three runs,
the range and peak process RSS. Once the launcher reuses JavaScript,
time `bend src/main.bend -- --help` separately to isolate the gains from
13A. For 13B, compare a clean build, an unchanged repeat and the first
run after an edit. Use build counts and behavior for CI assertions so
workstation timings stay out of pass/fail decisions.

Keep [Linux CI](CONTRIBUTING.md#reproduce-linux-ci) coverage and the target
of at most one minute per regular job, preferably under 30 seconds. Before
release, run the full suite including the [isolated sandbox trial](docs/integrations/sandbox.md).

```sh
make test verify demo mutation property-mutation
make check-source-cache
make integration-native
make integration
make check-completions CLI=./bin/git-inn
make check-cli-probe check-mcp
make check-docs check-version check-package
make sandbox
```

## Previous work

[Stage 12 plan](docs/archive/stage-12/plan.md) · [Earlier stages](docs/archive/README.md)
