# How string patterns affect a Bend CLI build

**The Git Inn v0.8.0 · Bend 2.0.41 · 16 December 2026**

Rewriting 20 of the 180 `case` rows containing string literals cut the
median native build time from **67.0 to 42.6 seconds**. Peak process memory
fell from **7.84 to 2.79 GiB**. Both binaries ran the same CLI test in
about 0.36 s. The difference was in the build.

The most useful change for day-to-day testing was to generate JavaScript
once and reuse it across processes. On the focused variant, building
and running a test took 6.60 s. Repeating it took 1.85 s. We confined
all changes to Bend source to disposable copies.

## How we chose the functions

[Bend issue #1266](https://github.com/bendlang/bend/issues/1266#issuecomment-6687648217)
describes how expanding a string pattern can duplicate other branches of a
match. We counted tagged nodes in function bodies just after Bend loaded
`src/main.bend` and its imports, before type checking. The eight largest
functions accounted for **83%** of the 5,873,064 occurrences. This count
describes the size of the expressions the compiler processes. It includes
dependencies and repeated occurrences of shared terms. It cannot tell
us how many distinct objects were allocated or how much time each took.

| Function in the original tree | Nodes | Cases with string literals |
| --- | ---: | ---: |
| `main.dispatch` | 1,779,871 | 9 |
| `cli/catalog.brief` | 1,326,901 | 3 |
| `cli/validate.shape` | 698,148 | 1 |
| `cli/validate.command` | 328,837 | 2 |
| `application/rooms.public_mode` | 270,267 | 2 |
| `cli/validate.help` | 167,575 | 1 |
| `terminal/zone.validate` | 151,006 | 1 |
| `main.execute` | 150,080 | 1 |

One striking example is [brief](https://github.com/bazer/the-git-inn/blob/v0.8.0/src/cli/catalog.bend#L193-L202).
It has just three literal cases, yet its body accounts for about 23% of
the original count. The other 50 literal cases in the same file belong
to three much smaller functions.

## Controlled changes

[The generator](variants.py) converts selected literal checks to
`String.eq` followed by a match on constructors. For a list of words it
classifies only the positions containing literals, keeping the original
list patterns for lengths, payloads and fallbacks. It leaves branch bodies
and row order intact. Each variant starts from the same unmodified source.

| Tree | Scope | Rows changed | Lines added, net | Nodes after load |
| --- | --- | ---: | ---: | ---: |
| base | Original | 0 | 0 | 5,873,064 |
| catalog | All four affected functions in the command catalog | 53 | 142 | 4,403,166 |
| focus | Eight largest function bodies | 20 | 126 | 1,003,602 |
| tags | Sixteen functions in seven files | 113 | 404 | 1,050,741 |

The last two sets overlap. The wider change leaves `public_mode` and
`zone.validate` untouched. We chose the focused set after inspecting
the original counts. For a production change
we would use small, named command variants and direct comparisons. The
generated code introduces extra helpers and can compare a word against
every candidate.

## Build and launch times

| Operation, seconds | base | catalog | focus | tags |
| --- | ---: | ---: | ---: | ---: |
| Check `cli/catalog.bend` in isolation | 3.47 | 0.13 | 0.97 | — |
| Check `main.bend` to the foreign code diagnostic | 11.98 | 8.77 | 3.42 | 2.49 |
| Emit JavaScript | 13.63 | 11.02 | 4.81 | 3.35 |
| Run `./git-inn --help` from source | 13.81 | 10.99 | 4.81 | 3.31 |
| Clean native build | 67.01 | — | 42.59 | 41.91 |
| Instructions test with prebuilt JavaScript | 1.91 | — | 1.86 | 1.80 |
| Instructions test with prebuilt native binary | 0.366 | — | 0.364 | 0.366 |

Native builds ranged from 65.00 to 67.40 s on base and from 41.97 to 42.90 s on
focus. Their peak memory ranges were 6.60–7.84 GiB and 2.54–2.79 GiB
respectively. JavaScript generation peaked at 5.91 and 1.69 GiB.

The times are medians of three runs for base and focus. We also ran the
isolated catalog check three times on catalog and both prebuilt tests
three times on tags. All other cells are single runs. A dash means we
skipped that measurement.
All checks of the isolated catalog passed. Every full `--check-only`
invocation exited 1 as expected because the application uses SQLite.
The diagnostic counts change when we introduce helpers.

The pattern count alone is a poor guide to where to start. Changing
only the three cases in `brief` cut the isolated catalog check by 72%.
Changing all 53 brought its peak RSS from 1,304 to 82 MiB. Across the
whole application, the focused edit saved more time than rewriting the
entire catalog. The wider edit gave the fastest source launch in its
single run. Loaded node counts alone do not predict the ranking.

## What the proof cache saves

We tried [bend-cache from v2.0.41](https://github.com/bendlang/bend/tree/v2.0.41/tools/bend-cache)
on the original code. It caches work for `--check-only`. Building, running
and checking a proof with `--verdict` still do the work themselves.

| Check, seconds | Plain | Empty cache | Warm cache | After edit, cached | After edit, plain |
| --- | ---: | ---: | ---: | ---: | ---: |
| Session proof | 0.128 | 0.158 | 0.126 | 0.115 | 0.117 |
| Catalog | 3.47 | 6.72 | 2.90 | 3.07 | 3.48 |
| Application | 11.98 | 23.26 | 10.51 | 10.77 | 11.91 |

Each target started with its own empty cache and the default 0.2 ms
threshold. Plain and warm columns use three runs each, five for the
proof. Other cells are single runs. During the three warm application
checks the tool skipped 81, 122 and 148 of 16,157 definitions. Peak
RSS dropped from 3,866 to 2,146 MiB. With the wider rewrite the warm
check took 2.53 s versus 2.49 s plain. We would keep the plain checker
as the default for this project.

For catalog and application checks we changed `Repeat the same task`
to `Repeat that same task` in `src/cli/catalog.bend`. For the proof we
changed the fallback in `commit_binding` in `src/domain/session.bend`
from `Some{binding}` to `None{}`. Both tools rejected the mutation at
`binding_lifetime` and highlighted the same line. Only plain Bend printed
the final path with `SESSION_PROOF.bend:111:7`.

## A shorter test loop

The project already supports `make -j1 ci-reference` followed by repeated
`make check-instructions CLI=./tests/git-inn`. Rebuild after edits.
We tried a small [wrapper](reuse.py) that makes this choice automatically
by hashing the paths and contents of `src/**/*.bend` once per command.
Each CLI call still starts a fresh process in Bend's bundled Bun.

| With the wrapper | base | focus | Runs each |
| --- | ---: | ---: | ---: |
| Build JS and run the instructions test | 15.74 s | 6.60 s | 1 |
| Repeat the test without edits | 1.91 s | 1.85 s | 3 |
| Run `help book` without edits | 81 ms | 77 ms | 5 |
| Change a help sentence and run `help book` | 13.95 s | 4.91 s | 1 |
| Repeat with that edit | 81 ms | 79 ms | 1 |

Both trees printed the edited text on the first attempt. Appending
`def broken() -> String:` with body `42` failed the build without running
the old JS. Restoring the file rebuilt the original help. This experiment
assumes exclusive access to the output, a fixed compiler and unchanged
package inputs. A shared cache would also need to track the toolchain,
dependencies and build options, and handle concurrent writers.

## Method and reproduction

[Individual samples](samples.csv) include elapsed seconds, peak RSS in
KiB, exit status, cache statistics and the command. The experiment ran
on openSUSE Tumbleweed x86-64, a Ryzen 9 5900X with 64 GiB RAM, Clang
23.1.7, SQLite 3.55.0 and Bend 2.0.41 with Bun 1.4.0. We timed one
command at a time with Python's `time.perf_counter_ns()` around GNU
time, including process startup and redirecting both streams to a file.
Each invocation used a fresh process. Packages were already downloaded.
The memory limit was 8.5 GiB with swap disabled. Peak RSS is the largest
individual process peak (`%M`) across samples. Concurrent workers can use
more memory. The machine was shared. Compare results within this session,
separately from the earlier developer experience report.

Start in the root of a clone containing the v0.8.0 tag and these scripts.
Use the [Linux prerequisites](https://github.com/bazer/the-git-inn/blob/v0.8.0/.github/actions/linux/action.yml).
The setup below uses the project's CI toolchain with SQLite 3.50.4.
To use an existing matching toolchain, link it as `tools` instead of
running `ci-tools.sh` and select the corresponding SQLite library.

```sh
set -eu
work=$(mktemp -d)
cp docs/archive/stage-12/bench/*.py docs/archive/stage-12/bench/nodes.ts "$work/"
mkdir "$work/base"
git archive 831357f7cad778ad6e586af0617261400cd78b6c | tar -xf - -C "$work/base"
cd "$work"
mkdir base/bin upstream logs
bash base/scripts/ci-tools.sh tools proofs
ln -s "$work/tools" base/.tools
export PATH="$work/tools/bin:$PATH" BENDTT="$work/tools/bin/bendtt"
export BEND_NO_TELEMETRY=1 BEND_LIBSQLITE="$work/tools/libsqlite3.so.0"
curl -fsSL https://codeload.github.com/bendlang/bend/tar.gz/4196f030447ad669a56a6fefa061203d8d0c1d5b |
    tar -xz --strip-components=1 -C upstream
python3 variants.py
(cd base && bend src/main.bend -o bin/warmup.js)
```

This runs one pass. Repeat the timed commands for more samples, removing
only the generated `bin/git-inn` before each native rebuild.
[The counter](nodes.ts) and cache run under the bundled Bun.

```sh
measure() {
    /usr/bin/time -f '%e s, %M KiB max RSS' "$@"
}
for tree in base catalog focus tags; do
    (
        cd "$tree"
        BUN_BE_BUN=1 bend ../nodes.ts src/main.bend > "../logs/$tree.json"
        if [ "$tree" != tags ]; then
            measure bend src/cli/catalog.bend --check-only
        fi
        measure bend src/main.bend --check-only || test "$?" -eq 1
        measure bend src/main.bend -o bin/source.js
        measure ./git-inn --help
        if [ "$tree" != catalog ]; then
            measure make -j1 build
            measure bash tests/instructions.sh ./tests/git-inn
            measure bash tests/instructions.sh ./bin/git-inn
        fi
    )
done
python3 parity.py
```

Run the following from the same directory. To try the other cache cases,
change the source path and choose a new cache filename for each target.
The proof and isolated catalog should exit zero before any edits.

```sh
(
    cd base
    export BUN_BE_BUN=1
    for run in cold warm warm warm; do
        measure bend ../upstream/tools/bend-cache/src/cache.ts \
            src/main.bend --stats --cache ../logs/base-cache-main.json || test "$?" -eq 1
    done
)
for tree in base focus; do
    (
        cd "$tree"
        for run in build reuse; do
            measure python3 ../reuse.py bash tests/instructions.sh ./tests/git-inn
        done
        measure python3 ../reuse.py ./tests/git-inn help book
    )
done
```

[The comparison](parity.py) matched exit codes, stdout and stderr for
72 command lines across four JavaScript builds and three native builds.
It covers help, version reporting and invalid inputs. On the focused tree
we also ran `make -j1 verify mutation` and all 27 integration suites with
each prebuilt client, using the other as the reference for view tests.
The JS watch test needs C headers and libc visible to Bun's embedded C
compiler. On this host we set `C_INCLUDE_PATH` and `LIBRARY_PATH` to the
project's local SDK for that run. These checks exercise real bookings,
recovery, maintenance and import. They cannot establish equivalence for
every possible input.

```sh
(
    cd focus
    make -j1 verify mutation
    INN_TEST_REFERENCE="$PWD/tests/git-inn" make -j4 integration-cli CLI=./bin/git-inn
    INN_TEST_REFERENCE="$PWD/bin/git-inn" make -j4 integration-cli CLI=./tests/git-inn
)
```
