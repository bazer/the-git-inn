# Stage 9D — Bounded checkout inspection

Full `status` (including watch refreshes) and ordinary `doctor` inspect up
to **four rooms per batch**. Set `REPO_POOL_INSPECTION_WORKERS=1` for serial
inspection or `2` for a lower cap. Other values use four. This is a per-client
limit. A single room runs inline.

[Views](../src/application/views.bend) uses Bend Base `IO.fork` and `IO.join`.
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

The following three-run medians include the guard on top of `3544fe3`.
Each triple lists **one / two / four** workers. The capability check adds
one child PID per view. The per-room child count is unchanged.

| Rooms | Command | Median ms | Peak KiB | Child PIDs per run | Peak Git probes |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | status | 50.99 / 51.30 / 51.33 | 10860 / 10824 / 10724 | 27 | 1 / 1 / 1 |
| 1 | doctor | 51.45 / 51.20 / 53.50 | 11196 / 11192 / 11152 | 27 | 1 / 1 / 1 |
| 10 | status | 421.00 / 222.11 / 134.44 | 13120 / 12968 / 12932 | 216 | 1 / 2 / 4 |
| 10 | doctor | 424.48 / 228.29 / 134.23 | 13220 / 13036 / 13252 | 216 | 1 / 2 / 4 |
| 10 slow | status | 830.42 / 544.91 / 434.05 | 13028 / 13060 / 12688 | 217 | 1 / 2 / 4 |
| 10 slow | doctor | 822.78 / 536.75 / 427.84 | 13436 / 13072 / 13012 | 217 | 1 / 2 / 4 |

### Before parent-death cleanup

Based on `88831ef`, Linux, Git 2.56.1, Bend 2.0.41, optimized native build.
Other jobs ran on this host. These are local observations, not CI thresholds.
The [benchmark](../tests/benchmark.py) extends the [fast status fixture](fast-status.md)
with clean independent clones of one local bare repository and no events.
The original serial binary measured 40.65, 336.85, 1581.60 and 3229.56 ms
for full status at 1, 10, 50 and 100 rooms respectively. The table compares
the same new binary at each limit on identical clones. JSON must match byte
for byte. Each triple lists **one / two / four** workers.

| Rooms | Command | Median ms | Peak KiB | Child PIDs per run | Peak Git probes |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | status | 44.58 / 39.87 / 40.21 | 11500 / 11540 / 11560 | 26 | 1 / 1 / 1 |
| 1 | doctor | 43.6 / 40.46 / 42.05 | 11420 / 11424 / 11336 | 26 | 1 / 1 / 1 |
| 10 | status | 345.59 / 166.78 / 106.19 | 13624 / 13436 / 13556 | 215 | 1 / 2 / 4 |
| 10 | doctor | 328.95 / 169.55 / 105.03 | 13528 / 13304 / 13452 | 215 | 1 / 2 / 4 |
| 10 slow | status | 753.39 / 496.92 / 404.07 | 13452 / 13340 / 13384 | 216 | 1 / 2 / 4 |
| 10 slow | doctor | 746.28 / 504.11 / 431.47 | 13424 / 13216 / 13252 | 216 | 1 / 2 / 4 |
| 50 | status | 1647.92 / 817.21 / 435.22 | 13908 / 14064 / 13532 | 1055 | 1 / 2 / 4 |
| 50 | doctor | 1641.29 / 807.09 / 416.57 | 14264 / 13572 / 13572 | 1055 | 1 / 2 / 4 |
| 100 | status | 3232.77 / 1650.07 / 1132.97 | 17880 / 17852 / 18324 | 2105 | 1 / 2 / 4 |
| 100 | doctor | 3364.74 / 1851.55 / 1494.82 | 18040 / 18236 / 17976 | 2105 | 1 / 2 / 4 |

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

The [inspection suite](../tests/inspection.sh) compares filtered and detailed
status and unhealthy doctor reports with a hidden clone, a dirty filename,
an active lease and a Git child terminated by signal. The native test also
checks minimal-PATH output and [terminates only the reader](../tests/inspection-interrupt.py)
with four probes asleep. It verifies all four exit and checks SQLite and
marker locks. It changes a tracking
ref between enumeration and verification, then pauses a probe while the
same room is booked and returned. It checks pool and marker lock availability
and a healthy follow-up report. The optional timeout case exercises the real
15-second deadline outside the regular CI budget. [Views tests](../tests/views.sh)
also reject any Git probe during fast status.
