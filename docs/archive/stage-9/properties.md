# Stage 9A reservation histories

> Archived for [Stage 9](https://github.com/bazer/the-git-inn/tree/2475ea2214f0f674fb14dd01ba547b470a4f319c). See the [current guides](../../README.md) for usage.

Run `make properties` from the checkout root. Both `make test` and
`make verify` depend on this target. The Linux proofs job requests both
in one Make invocation, so it runs the histories once.

[The test](../../../tests/properties.bend) draws 64 histories of 32 operations
for each seed (42, 731 and 2026). All names, ids, timestamps and credentials
are synthetic. Each history starts with an empty room. Only `book` can
open it. Other operations skip an empty room, which also lets the shrinker
delete a booking without having to repair the rest of the sequence.

| Operation | Expected behavior |
| --- | --- |
| `book` | Start a claim or reuse the same reservation. A pending or blocked operation reports interruption. A second claim cannot replace a held lease. |
| `conflict` | Changing the task or repository conflicts with the saved booking. |
| `foreign` | A different session and a wrong lease owner cannot start a return. |
| `leave` | Start a return from claimed, or require recovery. |
| `retry` | Restart the interrupted claim or return. A claimed room has nothing pending. |
| `stale` | Reject recovery and retain the binding on a late return result with a mismatched lease id. |
| `finish`, `fail` | Complete the pending operation or reject a late result. Only a verified successful return clears the binding. |

Leaving a claim or return pending models interruption. The test checks
the lease and saved binding against the original identity after every
step, including the final one. It weights `finish` three times as heavily
as each other operation to reach more returns and subsequent bookings.

## Replay a failure

The generator reports the first failing seed and zero-based trial.
It tries deleting chunks down to individual operations, restarting
after each accepted deletion. The result is deterministic and may
not be the shortest possible failing history. Copy the printed command
to run just the reduced operations, without generating new histories.

```sh
make replay-properties STEPS='book finish leave fail'
make replay-properties STEPS='book fail retry finish leave stale fail retry finish'
```

Run `make property-mutation` to reproduce the first example. The
[fixture](../../../tests/property-mutation.sh) changes a disposable copy of
`commit_binding` to drop the binding on a failed return. It requires
`bash scripts/ci.sh proofs` to exit unsuccessfully twice with the same
diagnostic, then checks that replay fails in that copy.

```text
FAIL seed=42 trial=6 reduced=book finish leave fail
make replay-properties STEPS='book finish leave fail'
```

The fixture then runs the replay and all three seeds on the original
model. Both must pass. If the generator or trial order changes, review
the reduced example and update the fixture and this record together.

## Dependencies and scope

Only the test imports `bend-kit-property@0.4.0.4` (property, generate
and shrink) by content hash `0xb5b63869b88da43e04bd5b1218a934c8`.
The package imports `bend-kit-random@0.2.0.0` and
`bend-kit-bytes@0.3.3.3`. Bend needs network access on a cold cache.
The executable, BendTT proof sources, `make mutation` and the real
Git and SQLite integration suites remain independent of the generator.
The generated histories exercise the pure decisions for one session
slot and one room. Integration tests cover locking and persistence.
