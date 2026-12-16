# Stage 6 verification and performance

> Archived for [Stage 6](https://github.com/bazer/the-git-inn/tree/2465e6a3feb2791f689f62b548c3b51fc5fba69c). See the [current guides](../../README.md) for usage.

Stage 6 passed the disposable-pool trial on Linux. Two owners claimed
separate clones, committed on different branches and returned their clones
after the remote advanced. Both local main branches reached the new tip,
both topic commits survived and `doctor` reported a healthy pool.

The [checklist](plan.md) describes the original failures. The baseline
was `68cd6c7`. The tested runtime is `d726969`, the benchmark driver is
`72be0a5` and the final proof additions are in `6fefc18`. The binary built
from a clean archive of the baseline matched the original byte for byte.

## Checks

| Command | Result |
|---|---|
| `make test verify demo` | Bend and BendTT accepted both proof files. Nine scenario groups, cleanup checks and the simulated recovery passed. |
| `make mutation` | Encoding a blocked claim as a blocked release failed specifically at `Laws.phase_roundtrip` in a temporary copy. |
| `make integration-native` | 47 checks passed, including installation outside the project. |
| `make -j5 integration` | 46 checks passed through the source launcher. Each suite used its own pool and remotes. |
| `make compare REFERENCE_CLI=/path/to/repo-pool` | The .NET client and The Git Inn agreed on discovery, synchronization, ownership, recovery and filtered history. |
| `make -W domain/phase.bend build` (now `src/domain/phase.bend`) | A simulated nested file change triggered a new executable build. |

The 27 core laws comprise 24 reservation and phase laws and the three
original Git decision laws. Additional proofs cover rejected and accepted
events, termination of automatic selection, the absence of the optional
token column in public projections, the wrong branch and disagreement with
the expected base or tracking revision. The proofs concern pure decisions.
Real SQLite writes, Git operations, terminal cleanup and actual output
remain covered by integration tests.

## Review findings and follow-up checks

- **6A.** Relative paths with a colon resolve from each clone. Tests also
  cover equivalent absolute paths, SCP-style addresses and existing
  ambiguous hashes. Marker recovery preserves the file and rejects a
  conflicting pool. Import checks cover option-like tokens, equals signs,
  invalid values and public IDs in JSON, tables and watch details. Long
  single-line and multiline output matches across runtimes. The terminal
  test forces a database failure after entering the alternate screen.
- **6B.** Git and checkout decisions carry typed reasons. The CLI reports
  failures after cleanup. The tests force failures on both sides of the
  first commit, acquire the marker lock again and check that a secondary
  cleanup failure cannot replace the original diagnostic.
- **6C.** Versions 1, 2 and 3 upgrade to equivalent version 4 schemas. Tests
  compare DDL, column defaults, constraints, indexes, foreign keys, lease
  contents and event order. Previews and rejected imports leave the old
  schema intact. A successful import commits both the upgrade and the data.
  A failed fetch after selection leaves the next candidate untouched.
- **6D.** The phase mutation failed as expected. The journal checks also
  specify the events for new claims, retries and synchronization outcomes.
- **6E.** The source launcher and staged installation ran from outside the
  repository. Runtime directories are searched recursively for build inputs.
- **6F.** The PTY suite navigated 16,400 events with gaps above the 32-bit
  range, including Page Up from End, filtered limits and sequence cursors.
  A concurrent insert preserved selection and the scroll position of an
  open snapshot. Returning to live mode displayed the new event.

## Measurements

For 100 clones and 16,400 events, paging reduced peak memory of
native history watch by 93%. The median time from a live refresh key
to a new frame fell from 379 ms to 108 ms.

| Client | First frame (ms) | Refresh (ms) | Peak (MiB) |
|---|---:|---:|---:|
| Native, baseline | 207.10 | 379.26 | 136.6 |
| Native, Stage 6 | 8.20 | 107.91 | 9.8 |
| Source, baseline | 3,162.60 | 440.02 | 1,867.9 |
| Source, Stage 6 | 2,833.46 | 110.13 | 1,422.8 |
| Repo Pool .NET | 557.20 | 300.00 | 138.0 |

The source launcher spends much of its first-frame time compiling the
program. The main remaining cost in native status is inspecting each
clone. With 100 clones it started 2,105 child processes and took
3.12 seconds at the larger history size. These checks cover working
trees, tracking, markers and in-progress Git operations. This change
preserves those checks.

The [complete measurements](verification.csv) include all five clients and
builds, 10, 50 and 100 independent clones, and zero or 16,400 events.
Each fixture used the same deterministic initial commit, a local bare
remote and its own pool. Registration and fixture creation were outside
the timed runs. The source launcher used the matching compiled client
for fixture setup.

The host ran Linux 7.3.8 on an AMD Ryzen 9 5900X with Git 2.56.1,
Bend 2.0.41, Clang 23.1.7, SQLite 3.55.0 and Python 3.13.18. The optional
reference was Repo Pool 0.1.0. Use a local filesystem, GNU time and
`strace` for the process counts.

```sh
make build
python3 tests/benchmark.py ./bin/git-inn --trace
python3 tests/benchmark.py ./git-inn --setup ./bin/git-inn --trace
python3 tests/benchmark.py /path/to/repo-pool --reference --trace
```

To repeat the baseline, run the same driver against the launchers and
binary built in a separate copy of `68cd6c7`. The driver prints CSV.
Each row reports median wall time over three runs and the maximum resident
set size reported by GNU time in KiB. For a claim and release, latency
sums the two commands and memory is the larger peak. Startup runs
`--version`. Status reads JSON. Filtered history selects up to 30 events
for one of eight owners. Watch uses a 120-column, 24-row terminal. Its
first measurement ends at the first displayed update. The refresh median
uses nine key-to-redraw samples across three sessions, including terminal
input polling. Each session requests three live redraws and quits.

Process counts come from a separate trace. They count descendant PIDs
that successfully executed a program, excluding GNU time and the client
itself. Trace overhead is excluded from the timings. The timing and memory runs
were repeated serially after the correctness suites had finished. Only
these serial timings and the separate process counts appear in the CSV.

### Query plans

SQLite's `EXPLAIN QUERY PLAN` showed an integer primary key range search
for new events and two range searches when browsing either side of an
anchor. The merge sorts only the two page windows. An explicit history
limit can require a scan of the bounded result. The End key reads from
the oldest matching events. No additional index or schema change was
needed. The live cache assumes an append-only event log. Changing the
filter or page height reloads the window. Opening an event reads its
public JSON by sequence.

## Remaining limits

- An old, ambiguous remote identity requires manual reconciliation. See
  the [recovery guidance](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#fast-forward-synchronization). No
  automatic rebinding or live pool migration is part of this release.
- The checkout lock serializes attempts. A future asynchronous worker
  would need a separate attempt ID persisted on each start and retry,
  checked on completion and initialized for pending leases during a
  schema upgrade. Stage 6 keeps the synchronous protocol and schema v4.
- Heartbeats still use wall-clock time. A backward clock adjustment can
  move a timestamp back. Event sequence remains the ordering key.
  A future monotonic policy would need to define how timestamps ahead
  of the clock affect staleness and imported leases. A stale heartbeat
  never transfers ownership.
- Benchmarks use local remotes and a single host. Network latency, hooks
  and concurrent workload can change results. The source launcher incurs
  compilation overhead on every invocation.
