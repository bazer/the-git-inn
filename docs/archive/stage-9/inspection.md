# Stage 9D — Bounded checkout inspection

> Archived for [Stage 9](https://github.com/bazer/the-git-inn/tree/2475ea2214f0f674fb14dd01ba547b470a4f319c). See the [current guides](../../README.md) for usage.

Full `status` (including watch refreshes) and ordinary `doctor` inspect up
to **four rooms per batch**. Set `REPO_POOL_INSPECTION_WORKERS=1` for serial
inspection or `2` for a lower cap. Other values use four. This is a per-client
limit. A single room runs inline.

[Views](../../../src/application/views.bend) uses Bend Base `IO.fork` and `IO.join`.
Native `Process.run` uses IO helper threads, so Git processes overlap without
a separate scheduler. In Bend 2.0.41's JavaScript runtime the call blocks the
event loop. A three-room trace of the emitted source build showed one
simultaneous Git probe at every setting for both commands. The same code
keeps Git execution serial there. No separate process pool is needed.

## Ownership and ordering

1. The coordinator filters and orders candidates, reads the pool ID and
   loads a batch of checkout records. Only the coordinator uses the pool
   connection. Workers receive values, including the registered config.
2. Each probe checks its own path and read-only binding with the existing
   registry gate. A refused gate yields the usual unavailable snapshot.
   A successful gate is closed before local snapshot inspection. Git and
   tracking validation still run in sequence within each room. Nothing
   fetches. The existing per-command limits and failure codes apply.
3. All forks are joined before projecting any result. The last job runs
   inline. Even a failed task returns through the join, so a failed sibling
   cannot strand a worker. Projection uses the original candidate order,
   token policy and per-row lease read transaction. No pool transaction
   spans the Git probes. Doctor consumes the same rows.
4. Only then does the next batch start. A slow room can delay that boundary.
   The cap bounds outstanding probes and unprojected details independently
   of pool size. As before, refs and leases can change during inspection.
   Full status is advisory and does not provide an atomic pool snapshot.

`status --fast` still uses one lease query with no per-room probes. Sandbox
diagnostics have separate writer and optional network checks. Those checks,
maintenance, checkout selection, booking, return and recovery retain their
existing execution and lock rules.

## Interruption

Bend 2.0.41's `Process.run` can kill a timed-out child while the caller
is alive. It has no parent-death option. Once per full view, the coordinator
checks `setpriv --pdeathsig KILL -- true`. If that fails (for example on a
minimal `PATH`), it falls back to one unguarded worker. An interrupted
fallback reader can leave its current Git command running.

On success, each Git read from marker validation through tracking and file
details starts with `setpriv --pdeathsig KILL -- env`. Both tools exec in
place. Linux kills the direct probe if its spawning thread dies after the
signal is armed. This does not cover the short startup window before
`setpriv` arms the signal, separately forked descendants or non-Git helpers.
Watch retains its terminal cleanup handlers. The existing per-command
15-second timeout and output limits still apply. Mutations continue to use
their own marker lock and never use this guard.

## Native measurements

The combined client at `01cfb5b` includes parent-death cleanup and the
[filesystem and hash changes](helpers.md). These measurements
used Linux, Git 2.56.1, Bend 2.0.41 and default native optimization.
Other builds shared the machine, particularly during the 50-room tests.
Compare limits within each row. Each triple lists **one / two / four**
workers. The benchmark requires byte-identical JSON at all three limits.

| Rooms | Command | Median ms | Peak KiB | Child PIDs per run | Peak Git probes |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | status | 52.31 / 52.69 / 58.58 | 11704 / 11640 / 11452 | 21 | 1 / 1 / 1 |
| 1 | doctor | 49.34 / 52.81 / 49.07 | 11288 / 11376 / 11208 | 21 | 1 / 1 / 1 |
| 10 | status | 420.11 / 217.43 / 126.89 | 13952 / 13692 / 13872 | 165 | 1 / 2 / 4 |
| 10 | doctor | 404.94 / 213.97 / 156.89 | 13276 / 13356 / 13532 | 165 | 1 / 2 / 4 |
| 10 slow | status | 874.96 / 544.32 / 447.94 | 13848 / 13552 / 13688 | 166 | 1 / 2 / 4 |
| 10 slow | doctor | 1025.17 / 557.40 / 446.39 | 13548 / 13588 / 13292 | 166 | 1 / 2 / 4 |
| 50 | status | 2846.99 / 1345.37 / 732.22 | 14204 / 13588 / 14036 | 805 | 1 / 2 / 4 |
| 50 | doctor | 2464.06 / 1030.27 / 544.64 | 13956 / 13724 / 13788 | 805 | 1 / 2 / 4 |
| 100 | status | 4097.54 / 1995.98 / 1010.62 | 18836 / 18660 / 18212 | 1605 | 1 / 2 / 4 |
| 100 | doctor | 3860.36 / 2036.75 / 1035.77 | 18784 / 18504 / 17940 | 1605 | 1 / 2 / 4 |

The original serial client at `88831ef` took 40.65, 336.85, 1,581.60
and 3,229.56 ms for full status at 1, 10, 50 and 100 rooms in a separate
run. The [standalone inspection measurements](https://github.com/bazer/the-git-inn/blob/5cbb7fc17cf26684500273f246818c4cdc1310a6/docs/stage-9-inspection.md#native-measurements)
isolate the guard from the helper changes. At ten rooms the combined
client used 165 children per view, down from 216 with the guard alone.

Each time is the median of three launches and memory is the highest GNU
time maximum RSS across those launches, not summed process-tree memory.
A separate `strace -ff -ttt` pass counts each PID with a successful exec
once, excluding time and the client. Peak Git counts overlapping intervals
from successful `git -C` exec to process exit. The slow case wraps Git for
all rooms and adds one 250 ms sleep to the first room's status call.
Compare limits within that case because the wrapper also adds overhead.

Four gave the lowest multi-room medians while preserving child counts.
Two is useful on constrained hosts. A single checkout has no parallel work.
The cap also limits contention when multiple clients refresh simultaneously.

## Reproduction

```sh
make build
python3 tests/benchmark.py bin/git-inn --inspection --trace --sizes 1 10 50 100 --runs 3
python3 tests/benchmark.py bin/git-inn --compare-status --trace --runs 3
.tools/bin/bend src/main.bend -o bin/source.js
python3 tests/benchmark.py tests/git-inn --setup bin/git-inn --inspection --trace --sizes 3 --runs 1
INN_TEST_INSPECTION_TIMEOUT=1 bash tests/inspection.sh bin/git-inn
INN_TEST_INSPECTION_TIMEOUT=1 bash tests/inspection.sh tests/git-inn
```

The [inspection suite](../../../tests/inspection.sh) compares filtered and detailed
status and unhealthy doctor reports with a hidden clone, a dirty filename,
an active lease and a Git child terminated by signal. The native test also
checks minimal-PATH output. Both runtimes [terminate only the reader](../../../tests/inspection-interrupt.py)
with active probes asleep, four for native and one for JavaScript. The test
verifies that every probe exits and checks SQLite and marker locks.
It changes a tracking ref between enumeration and verification, then pauses a probe while the
same room is booked and returned. It checks pool and marker lock availability
and a healthy follow-up report. The optional timeout case exercises the real
15-second deadline outside the regular CI budget. [Views tests](../../../tests/views.sh)
also reject any Git probe during fast status.
