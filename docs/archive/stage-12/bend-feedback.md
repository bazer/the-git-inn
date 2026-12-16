# Building a Git CLI with Bend 2.0.41

**Checking our session proofs took 175 ms. Running `--help` from source
took about 20 seconds per invocation, even without edits.** That difference
shapes how we work. We check proofs as we edit and generate JavaScript
once before running a suite of CLI tests.

[The Git Inn](https://github.com/bazer/the-git-inn/tree/v0.8.0) manages a
pool of local Git clones on Linux. Developers and coding agents can reserve
a clone and resume work across processes. Losing the record that ties a
session to a reservation can leave a worker unable to return the clone.

We would choose Bend again for the reservation logic. Two improvements
would help us most in day-to-day application development.

1. Reuse work across invocations when imports are unchanged.
2. Let us check application types independently of proof eligibility.

## A proof we rely on

The [decision type](https://github.com/bazer/the-git-inn/blob/v0.8.0/src/domain/pool.bend#L40-L43)
makes an important rule visible at a glance.

```bend
type Decision is Data:
  Applied{state: State, event: LeaseEvent}
  Rejected{reason: Reason}
```

A rejection has nowhere to put a replacement state or a history event.
Another rule depends on several inputs. We may clear a session binding
only when an authorized return completes successfully. The
[law](https://github.com/bazer/the-git-inn/blob/v0.8.0/proofs/SESSION_PROOF.bend#L86-L112)
checks the same [transition](https://github.com/bazer/the-git-inn/blob/v0.8.0/src/domain/session.bend#L111-L128)
that [session storage calls](https://github.com/bazer/the-git-inn/blob/v0.8.0/src/storage/sessions.bend#L134).

We changed the fallback in `commit_binding` from `Some{binding}` to `None{}`.
The module still passed `--check-only`. Running the proof with `--verdict`
caught the change at `binding_lifetime`, in the case where the clone was
still claimed. Bend showed both sides of the failed equality. A short trace
back from the highlighted `{==}` to `commit_binding` would help locate the edit.

Our [mutation test](https://github.com/bazer/the-git-inn/blob/v0.8.0/tests/mutation.sh)
repeats this check in a temporary copy. We test actual Git operations, SQLite
transactions and interrupted processes separately.

## Where the time goes

Three consecutive launches of `./git-inn --help` took 20.08, 20.50 and
18.88 seconds. Our
[source launcher](https://github.com/bazer/the-git-inn/blob/v0.8.0/git-inn)
runs `bend src/main.bend -- --help` in a fresh process each time.
The help path needs no pool. The generated JS and the native binary
printed identical output in 94 ms and 1.5 ms respectively (medians of
11 fresh processes each, after compilation). JS timings ranged from
55 to 184 ms.

| Operation | Runs | Median wall time | Peak RSS |
| --- | ---: | ---: | ---: |
| Check the session module | 5 | 0.120 s | 86 MiB |
| Run session scenarios | 5 | 0.141 s | 93 MiB |
| Verify session proofs with `--verdict` | 5 | 0.175 s | 96 MiB |
| `make verify` (model tests, histories and three proof files) | 3 | 2.33 s | 311 MiB |
| Report a type error via `src/application/instructions.bend` | 3 | 1.04 s | 448 MiB |
| Report the same error via `src/main.bend` | 3 | 5.86 s | 1,926 MiB |
| Check the unmodified CLI up to the foreign code diagnostic | 1 | 12.79 s | 4,320 MiB |
| Run `--help` from source | 3 | 20.08 s | 6,021 MiB |
| Emit JavaScript | 1 | 17.37 s | 5,855 MiB |
| Clean native build, default optimization | 1 | 92.62 s | 7,587 MiB |

Our [instructions test](https://github.com/bazer/the-git-inn/blob/v0.8.0/tests/instructions.sh)
starts a new process for each CLI command. It took **276.56 s** from source,
**2.46 s** with generated JS and **0.39 s** with the native binary
(one run per mode, using disposable local clones). The latter two times
exclude the build. Adding the 17.37 s to emit JS gives about 20 seconds
for one build and test cycle. Our test design multiplies the cost of
starting from source.

We saw memory pressure when several workers compiled in parallel.
We now coordinate large builds and share the output for identical inputs.
The table gives individual process peaks for serial runs.

We would welcome reuse of unchanged imports across invocations or a
persistent checker. A breakdown of time and memory by compiler phase
would help us decide where splitting modules would pay off.

## What we learned from changing string patterns

In a [follow-up experiment](https://github.com/bazer/the-git-inn/blob/0ac38e193165eafbe5ab7411adc0250f973f2ddd/docs/archive/stage-12/bench/README.md)
we measured the original release again alongside three disposable variants.
Workstation load varied between sessions. The comparisons below use only
the new runs.

Eight functions accounted for 83% of the nodes we counted in lowered
function bodies after loading the application. In those functions we
replaced 20 literal pattern rows with string comparisons and matches on
constructors. Across three runs per variant, median source launch time
fell from 13.81 to 4.81 s. Native builds went from 67.0 to 42.6 s, with
peak process memory falling from 7.84 to 2.79 GiB. Both prebuilt binaries
ran the instructions test in about 0.36 s.

Our [short help formatter](https://github.com/bazer/the-git-inn/blob/v0.8.0/src/cli/catalog.bend#L193-L202)
has just three string cases. Changing those alone reduced the isolated
catalog check from 3.47 to 0.97 s. Is there a way to spot this expansion
in the compiler today, or an idiom that avoids it while keeping readable
patterns?

We also tried [bend-cache](https://github.com/bendlang/bend/tree/v2.0.41/tools/bend-cache).
With a warm cache, checking the original application took 10.51 s versus
11.98 s with plain Bend. The cache applies to `--check-only`. Reusing
generated JavaScript remains our quickest way to repeat a CLI test
without a native build.

## Diagnostics that would save an edit

Ordinary type errors are a strength. Passing `db` where `guide` expects a
repository name underlines the exact argument, prints `expected : String`
and `observed : U32`, and shows the local types. Omitting `Blocked` from a
match names the missing constructor. Both are immediately actionable.

For each of the next examples, save the snippet alone as `case.bend` and
run `bend case.bend --check-only`. All three exit 1 and begin with
`SOME PROOFS FAIL`, just like the broken proof above.

### An application with foreign imports

```bend
import Base
import 0x541e18196d74b5837e33acb4d6c3db64/sqlite.bend as S
```

With only these imports, Bend reports `14 defs rely on unsafe or foreign code`.
On our full entry point the count is 309. The detailed message explains
the restriction, but the headline and exit status make it difficult for
an editor or CI job to tell whether an application edit is well typed.

Could a type-checking mode report unverified dependencies separately and
still succeed on a well-typed application? We want `--verdict` to
stay strict. It would also help to see the first dependency path to a foreign
call, with the full list available on demand.

### A missing colon

```bend
import Base

def ready(free: Bool) -> Bool:
  match free
    case True{}:
      True{}
    case False{}:
      False{}
```

Bend highlights the first `case` on line 5 and reports
`a match heading this case (this case is orphaned)`. Pointing to the end of
line 4 and suggesting `match free:` would put the cursor on the fix.

### A value consumed twice

```bend
import Base

def twice(n: U32) -> U32:
  (n + n : U32)
```

Bend reports `n (consumed more than once)` and underlines the parameter
declaration. Marking both uses would help when they are many lines apart.
For a copyable value like this one, a suggestion to use `+n` would also
teach the rule. We checked both of these small fixes with the compiler.

## Writing application code

Matching several values at once makes our [session rules](https://github.com/bazer/the-git-inn/blob/v0.8.0/src/domain/session.bend#L88-L105)
read like a decision table. We spend more time on type annotations in
the [IO helpers](https://github.com/bazer/the-git-inn/blob/v0.8.0/src/application/common.bend#L7-L22),
where `Result<&1, &1, Problem, A>` occurs repeatedly. To
[count the pieces of a split string](https://github.com/bazer/the-git-inn/blob/v0.8.0/src/application/instructions.bend#L12),
we write `List.length(&2, String, parts)`.
An editor action that fills in unambiguous arguments would help while
keeping the checker simple.

## Reproduce the measurements

We used [The Git Inn v0.8.0](https://github.com/bazer/the-git-inn/tree/831357f7cad778ad6e586af0617261400cd78b6c)
(43 Bend files, 6,498 lines under `src/`) on openSUSE Tumbleweed x86-64,
AMD Ryzen 9 5900X, 64 GiB RAM, Clang 23.1.7 and SQLite 3.55.0.
We used a source archive with cached Bend packages and no build products.
We ran commands serially with an 8.5 GiB memory limit and swap disabled
for the measurements. Workstation load varied. These are observations
from one shared machine.

We timed fresh processes with Python's `time.perf_counter_ns()`, including
startup. The table includes the overhead of GNU time, which recorded peak
RSS (`%M`, highest sample, converted from KiB to MiB). We timed the
prebuilt help commands directly.

For a fresh Linux environment, use the [CI prerequisites](https://github.com/bazer/the-git-inn/blob/v0.8.0/.github/actions/linux/action.yml).
The [setup script](https://github.com/bazer/the-git-inn/blob/v0.8.0/scripts/ci-tools.sh)
downloads Bend 2.0.41, builds BendTT and supplies SQLite 3.50.4. Skip
the setup and export lines if your toolchain is already configured.
The first application build can download dependencies.

```sh
git clone --branch v0.8.0 --depth 1 https://github.com/bazer/the-git-inn.git inn-080
cd inn-080
bash scripts/ci-tools.sh .tools proofs
export PATH="$PWD/.tools/bin:$PATH" BENDTT="$PWD/.tools/bin/bendtt"
export BEND_LIBSQLITE="$PWD/.tools/libsqlite3.so.0" BEND_NO_TELEMETRY=1
mkdir -p bin
bend src/main.bend -o bin/warmup.js
```

This shorter recipe runs each case once and reports wall time in
hundredths of a second. Time `make -j1 build` in a fresh checkout, before
`bin/git-inn` exists. Later calls can reuse the binary.

```sh
measure() {
    /usr/bin/time -f '%e s, %M KiB max RSS' "$@"
}
measure bend src/domain/session.bend --check-only
measure bend tests/session.bend
measure bend proofs/SESSION_PROOF.bend --verdict
measure make -j1 verify
make -j1 mutation
measure bend src/main.bend -o bin/source.js
measure ./git-inn --help
measure make -j1 build
measure bash tests/instructions.sh ./tests/git-inn
measure bash tests/instructions.sh ./bin/git-inn
# Optional, several minutes
measure bash tests/instructions.sh ./git-inn
```

To measure the prebuilt launchers, run this from the same directory.

```sh
python3 - <<'PY'
import statistics, subprocess, time
for cli in ("./tests/git-inn", "./bin/git-inn"):
    samples = []
    for _ in range(11):
        start = time.perf_counter_ns()
        subprocess.run([cli, "--help"], stdout=subprocess.DEVNULL, check=True)
        samples.append((time.perf_counter_ns() - start) / 1e6)
    print(cli, statistics.median(samples), "ms")
PY
```

The final three checks should each exit 1. The first reports foreign
dependencies. The other two point to the wrong argument, `db`, in a
temporary copy. Run them in a shell without `set -e`.

```sh
measure bend src/main.bend --check-only
(
    scratch=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$scratch"' EXIT
    cp -r src "$scratch/"
    file="$scratch/src/application/instructions.bend"
    sed -i 's/return guide(root, repo)/return guide(root, db)/' "$file"
    measure bend "$file" --check-only
    measure bend "$scratch/src/main.bend" --check-only
)
```
