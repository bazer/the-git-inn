# The Git Inn — Stage 6 plan

**Proposed on 13 December 2026**

The review covered version 0.5.0 with Bend 2.0.41 on Linux before the move to
this repository.

The goal is to make the client dependable enough for a trial on a disposable
project. Start with **remote identity**. The client can currently hand out a
checkout from the wrong repository. Then make sure a failed registration
cannot disable the pool and every imported reservation can be returned.

The review reproduced six failures even though all 21 main laws, nine model
test groups, 35 native integration checks and the optional .NET comparison
passed. The checkboxes below track work in the main project. The review
experiments ran in isolated copies.

## What to preserve

- Keep application logic in Bend. The original Repo Pool CLI
  remains optional for comparisons. Building and running the client must
  remain independent of .NET and DataLinq.
- Keep each checkout locked across its Git operation. Keep network calls
  outside pool write transactions. Commit each lease change and its history
  event together.
- A stale heartbeat never grants ownership. A failed sync retains the lease.
  Once a claim has been saved, `claim auto` must stop searching.
- Use temporary pools, independent clones, local remotes and synthetic
  credentials for every test. Give each implementation its own clones.

## 6A — Fix the six reproduced failures

Add a failing test before each fix. Each case below describes how to
reproduce the failure on the baseline and what the test should assert.
Keep fixes separate from directory moves. Introduce the small parts of
6B needed for cleanup as the failures are addressed.

### High priority

- [x] **A1. Distinguish local remotes that contain a colon.** Create two
  unrelated bare repositories in different directories. Give each a sibling
  clone whose remote is `../remote:main.git`. Both registrations currently
  succeed under one logical repository. In [remote.bend](git/remote.bend),
  distinguish local paths, URI addresses and SCP-style addresses before
  hashing. Resolve local paths from each clone. In [tests/sync.sh](tests/sync.sh),
  require `remote_mismatch` on the second registration and verify that two
  paths to the same repository still work. For existing ambiguous hashes,
  report the mismatch and document recovery before changing any binding.

- [x] **A2. Contain an incomplete checkout marker.** Import history for a
  missing checkout, recreate it and run `checkout add` with the wrong name.
  [Registration](storage/registry.bend) can leave an empty marker database. Reading
  its missing `binding` table then aborts the entire command. Distinguish
  missing, incomplete, busy and conflicting markers. In
  [tests/discovery.sh](tests/discovery.sh), require `status` to show the
  affected checkout as unavailable, `doctor` to identify it with exit code 4
  and `claim auto` to select a healthy sibling. Retry the correct registration
  without deleting the lock file or taking over another pool's binding.

- [x] **A3. Make imported tokens usable.** Import an active lease whose
  synthetic token starts with `--`. The [importer](application/legacy.bend) accepts it
  but the [argument parser](cli/args.bend) rejects it. Support
  `--token=VALUE` alongside the existing syntax, splitting only at the first
  equals sign. Cover already imported leases as well as new imports.
  [tests/import.sh](tests/import.sh) should exercise heartbeat, release and
  recovery with the original token. Any unsupported value must fail the
  preview and the actual import before persistent changes.

### Medium priority

- [x] **A4. Keep legacy event identifiers private.** Use synthetic history
  where an event ID contains its reservation token or equals a different
  active token. [History output](application/views.bend) currently checks only exact
  equality with the same event's reservation ID. Give imported events a
  stable public identifier and retain the original in private metadata.
  Cover existing imports, repeated imports, JSON, tables and watch details.
  Update the [import test](tests/import.sh) that currently expects the
  original ID and document the public output change.

- [x] **A5. Restore the terminal on errors.** Trigger a database read
  failure after [watch.bend](terminal/watch.bend) enters the alternate screen.
  The current error path can skip `leave()`. In
  [tests/watch.py](tests/watch.py), inject the failure independently of A2
  so the test stays meaningful after the marker fix. Check the original
  error code, terminal input flags, cursor visibility, line wrapping and
  return to the original screen. Retain the tests for `q`, Ctrl+C and SIGTERM.

- [x] **A6. Render long details in both runtimes.** Create a claim with a
  24,000-character task and run `status --table --width 100 --details --color never`.
  The source runtime overflowed its stack while splitting the formatted
  JSON in [screen.bend](terminal/screen.bend). Use bounded or tail-recursive text
  processing and preserve newlines and control-character filtering.
  Extend [tests/views.sh](tests/views.sh) with long single-line and multiline
  inputs. Compare source and native output against the same saved lease and
  verify the last part of the task is present.

## 6B — Make error handling predictable

- [x] Introduce typed results for Git failures and checkout availability.
  Start with [sync.bend](git/sync.bend) and [service.bend](application/service.bend).
  Replace empty-string success values and repeated string comparisons with
  explicit cases. Preserve codes such as `dirty_checkout`, `remote_changed`
  and `base_ahead` when writing JSON and storing errors in SQLite.
- [x] Move process termination out of [shared helpers](application/common.bend). Let the
  code that owns a transaction, lock or terminal restore it before returning
  an error. Let [main.bend](main.bend) choose the exit code and output stream.
- [x] Test failures before and after the first commit and during cleanup.
  Verify that a subsequent process can acquire the lock, a saved reservation
  remains recoverable and the original diagnostic survives cleanup.

## 6C — Separate persistence from decisions

- [x] Extract the mapping between a reservation phase and the `state` and
  `operation` columns from [leases.bend](storage/leases.bend). Use the same functions
  in the production reader, writer and proofs. Keep the mapping independent
  of the SQLite binding so BendTT can check it.
- [x] Separate schema creation and numbered upgrades from
  [registry.bend](storage/registry.bend). Compare fresh databases with databases
  upgraded from versions 1, 2 and 3 to version 4. Check columns, defaults, constraints,
  indexes, foreign keys, active leases and event ordering. Preserve the
  rollback of schema changes during `import --dry-run`.
- [x] Share the decision to skip a candidate or stop searching between
  [the model](domain/pool.bend) and [the CLI](application/service.bend). Today the CLI calls
  `P.auto` on one candidate at a time and separately decides when to continue.
  Keep the lock and state recheck for each candidate. Test that a failed
  fetch after a saved claim leaves every later candidate untouched.

## 6D — Extend the verified rules

The review verified the six laws below with BendTT in an isolated copy.
All 35 native integration checks passed there. Deliberately encoding a
blocked claim as a blocked release broke `phase_roundtrip` while the original
proofs still passed. This is the first proof to add after extracting the
phase mapping.

| Proposed law | Property |
|---|---|
| `phase_roundtrip` | Encoding and decoding any of the five phases returns that phase. |
| `free_rejects_actions` | An action requiring a lease cannot create one on a free checkout. |
| `invalid_lease_rejected` | A free checkout rejects an invalid lease with `InvalidLease` regardless of readiness. |
| `wrong_completion_rejected` | A pending claim cannot accept a release result, or vice versa. |
| `blocked_needs_retry` | A blocked operation rejects completion until explicitly retried. |
| `duplicate_completion_rejected` | A claimed checkout rejects additional completion events. |

- [x] Include all six in `make test` and `make verify` for a total of 27 main
  laws. Repeat the deliberate encoding error in a disposable copy and confirm
  the new proof fails.
- [x] Next, prove that accepted decisions select the correct event, rejected
  decisions emit none, and the shared selection rule stops after a saved
  claim. Extend [the Git proofs](proofs/SYNC_PROOF.bend) to cover the wrong branch
  and agreement between HEAD, the base branch and the expected upstream tip.
  Keep transaction atomicity and real Git behavior under integration tests.
- [x] Explore separate Bend types for public and private lease data. Prove
  that the default status and history projections omit the token field.
  Keep A4 as an output test because a legacy ID can contain the same text.

Two proposals need design decisions first. To reject a late result from an
earlier attempt of the **same** operation, the model needs an attempt identity
distinct from the reservation ID. To guarantee monotonic heartbeat timestamps,
define how the client handles a clock that moves backwards. Record the chosen
semantics and migration impact before changing either rule.

## 6E — Organize modules by responsibility

Move files in small commits after the behavior changes. Keep `main.bend` as
the entry point. Use these directories as a guide when splitting modules.

| Directory | Responsibility |
|---|---|
| `domain/` | Reservation transitions, selection and pure Git readiness rules |
| `application/` | Claim and release workflows, registration, discovery and import |
| `storage/` | SQLite access, schema, migrations, lease encoding and history |
| `git/` | Git processes, remote identity, fetch, switch and fast-forward |
| `cli/` | Argument parsing, command dispatch, JSON and exit codes |
| `terminal/` | Tables, watch state, keyboard input and time zones |
| `proofs/` and `tests/` | Laws, proofs, model scenarios and isolated process tests |

- [x] Update imports, documentation links and [Makefile](Makefile)
  dependencies with each move. The current `*.bend` wildcard only tracks
  top-level files. Verify that editing a nested runtime module rebuilds the
  executable and that the installed CLI works outside the source directory.

## 6F — Measure before optimizing

- [ ] Capture a baseline for `status`, filtered `history`, `history --watch`
  and a claim/release cycle. Use 10, 50 and 100 independent clones. Include
  an empty history and a history with 16,400 synthetic events. Record versions,
  fixture sizes, run count, median latency, peak memory and subprocess count.
  Measure startup separately from watch refreshes.
- [ ] Compare source and native Bend. Where the reference CLI is available,
  repeat equivalent operations on a separate pool. Use local remotes and
  the same initial commits. Keep correctness checks separate from timings.
- [ ] Investigate [watch refreshes](terminal/watch.bend) first. They currently load
  history as JSON and [decode it again](terminal/screen.bend) before selecting visible
  rows. Try paging by sequence, fetching new events incrementally and loading
  details on demand. Check query plans before adding indexes. Repeat the
  measurements and verify that selection, scroll position and open details
  remain stable while another process writes events.

## Completion checks

Run from the project directory on Linux.

```sh
make test verify demo
make integration
make integration-native
```

Run [the optional comparison](docs/guide.md#development-and-testing) when
the reference CLI is available. Record the tested commit, commands, results,
remaining risks and benchmark data.
The first trial can proceed when all six regression cases pass in both
runtimes, the 27 main laws verify, upgrades preserve active reservations
and the existing concurrency and recovery tests still pass. Use a disposable
pool for that trial and keep any migration of a working pool a separate decision.
