# Two-worker pilot

Run this optional trial from the source checkout after `make check-package`.
Use a trusted local copy of a small public project with the base branch
present under `refs/heads`. The example's first clone is the only network
step. Skip it if you already have a copy.

```sh
sample=$(mktemp -d)
git clone --bare https://github.com/octocat/Hello-World.git "$sample/public.git"
git -C "$sample/public.git" rev-parse refs/heads/master
tag="v$(cat VERSION)"
python3 tests/pilot.py "$sample/public.git" master \
  --cli "bin/$tag/git-inn-$tag-linux-x86_64"
```

The [Python 3 harness](../tests/pilot.py) defaults to `bin/git-inn`. It
makes a separate bare copy via Git's file transport and creates a temporary
pool with two independent clones. It uses a temporary home, explicit sessions
and fresh shells. It runs no project code and pushes nothing. The names
`pilot-one`, `pilot-two` and `pilot-note.txt` must be available. The harness
removes its own temporary directory. The input copy under `$sample` remains
yours to remove. Ordinary suites need no public checkout.

## Source workflow

Before creating the pool, the harness runs `git inn help commands` and
the help for `pool create`, `book`, `room`, `resume`, `leave` and `retry`
in fresh shells. It uses `pool create SOURCE 2 --base-branch BRANCH`
with the default `on-book` policy. It compares `pool --json` before and
during two simultaneous bookings and checks live reservations with `status`.
One worker repeats its booking after losing the reply. Both verify their
paths and branches. One tries to return a dirty room, confirms the booking
remains blocked and saves the work. With the mirror offline, that worker
runs `retry` and the other runs `leave`. Both branches must survive and
both rooms must be free. The earlier measurements below used older builds.

## Early rehearsal on 2026-12-14

The public project's `master` was at
`7fd1a60b01f91b314f59955a4e4d4e80d8edf11d`. Setup defaults to `main`,
so pass the actual base explicitly. Both builds used Bend 2.0.41 and
schema 5 on openSUSE Tumbleweed x86-64 with Git 2.56.1 and SQLite CLI
3.55.0. The baseline was 0.5.0 at `ef65653`. The local 0.6.0 package
at `96dd9eef68f410a1812337fb335bd0956909cb6b` passed `make check-package`.
Its local SHA-256 was
`ffcbb9f60497abfa816e3a27d4b54534437009fc196701d91705f34abf82dff8`.
Use the published checksum for a release download. These wall-clock samples
include process startup and concurrent machine load.

| Operation (ms) | Baseline | Local package |
|---|---:|---:|
| Setup | 201 | 338 |
| Concurrent bookings | 105 / 110 | 196 / 220 |
| Repeat after discarded stdout | 13 | 33 |
| Resume in new shells | 15 / 13 | 25 / 27 |
| Room lookup from pool root | 21 / 21 | 44 / 42 |
| Blocked return | 35 | 63 |
| Offline retry / ordinary leave | 61 / 62 | 87 / 83 |
| Final status / doctor | 68 / 62 | 88 / 130 |

Both trials passed. The first worker lost its reply after a successful
booking. Repeating the task returned the reservation ID seen in status.
Each worker resumed on its own branch and selected its own canonical path.
An uncommitted file caused exit 4 with `release_blocked` and `dirty_checkout`.
The original reservation retained its pending release. After both commits,
the harness moved the mirror offline. Under `on-claim`, retry and leave
restored the original base, preserved both branch contents and left two
free rooms and a healthy pool. No blocking failure surfaced. The trial uses
local transport and shell workers. It does not test a hosted Git service,
a T3 repository picker or a process crash during a fetch.

A separate cold-restore trial used a 0.5.0 binary at `c791763` to create
a schema 4 pool and complete a claim and release. Opening it with the local
package preserved all four detailed events and `ff-only`. The original
client refused schema 5 with `schema_version` (exit 2). Restoring the pool
and external clone together at their original paths passed the old doctor
and history comparison. A second upgrade, book, resume and leave passed.
The [migration suite](../tests/migrations.sh) also checks a reconstructed
schema 4 snapshot with a live session across restore and upgrade.

For each release, record the exact revision, dependency versions, digest,
sanitized timings, any confusing steps and failures in the issue for that
release, as in [0.7.0](https://github.com/bazer/the-git-inn/issues/68).

## Combined rehearsal on 2026-12-14

The same mirror, dependencies and two-worker trial passed with the optimized
local package from [the combined candidate](https://github.com/bazer/the-git-inn/commit/8946982e548ad912d46da19df1e9a213d21682ce).
The binary reported 0.6.0, Bend 2.0.41 and schema 5. Its local SHA-256 was
`50aa950581542d380e972f7abfe5714e1925dd98b1d1e1b38e45ee7cfa792326`.

| Operation | Elapsed (ms) |
| --- | ---: |
| Setup | 220 |
| Concurrent bookings | 110 / 114 |
| Repeat after discarded stdout | 16 |
| Resume in new shells | 13 / 14 |
| Room lookup from pool root | 24 / 23 |
| Blocked return | 39 |
| Offline retry / ordinary leave | 57 / 62 |
| Final status / doctor | 61 / 62 |

Both work branches survived. Both rooms were free and doctor reported a
healthy pool. The staged sandbox test, schema upgrade, cold restore and
packaged CLI checks also passed. Repeat the rehearsal on the exact commit
selected for release. See the [release checklist](releases.md#prepare-a-release).
