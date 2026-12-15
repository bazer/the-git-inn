# How reservations work

A room is an independent Git clone. A lease records who holds it. A private
session binding lets the client find and verify that lease across processes.
The client stores both in SQLite. No server monitors the owner or expires
a reservation.

## From a command to a decision

[Session commands](../src/application/sessions.bend) assemble a snapshot
from the binding, registry and current lease. The [session model](../src/domain/session.bend)
decides whether to search, reuse a room, refresh a heartbeat, start a
return, recover an operation or refuse the request. The [reservation
model](../src/domain/pool.bend) computes the next state and event.

The key is the canonical pool root and stable session name. Changing the
task or repository cannot open a second slot. Only a new booking with a
`Search` decision can examine candidates. Repeating a verified booking with the
same task and repository recovers the original room after a lost response.
A missing binding with an existing lease for that owner stops the search.
Never reconstruct credentials from the room's current occupant.

| Lease before the operation | Pending state | Success | Git failure |
| --- | --- | --- | --- |
| No lease | `claiming` | `claimed` | `blocked` with operation `claim` |
| `claimed` | `releasing` | No lease (`free`) | `blocked` with operation `release` |

A stale heartbeat leaves ownership unchanged. A room without a lease can
still be unavailable if its marker or Git checks fail.

## Locks and transaction boundaries

The [booking path](../src/application/sessions.bend) serializes requests
for the same session with `BEGIN IMMEDIATE` on a persistent
`session-<hash>.db` file in the pool data directory. Keep that file in
place so competing processes lock the same inode.

1. The [service](../src/application/service.bend) examines one candidate at
   a time. Each clone's `.git/repo-pool-bend.db` marker binds it to the
   pool and room. A separate SQLite connection holds the marker's writer
   lock throughout the operation. The service rechecks configuration and
   readiness under that lock.
2. In a short pool write transaction, the service reads the lease again
   and repeats the decision. [Session storage](../src/storage/sessions.bend)
   verifies existing bindings against the registry, reservation ID, owner
   and token. The transaction commits the pending state, any new binding
   and the history event together.
3. Git runs while the marker stays locked. The pool writer is free, so a
   slow fetch cannot hold up bookings in other clones. [Git mutations](../src/git/local.bend)
   also hold a Linux `flock` on the marker in the Git process itself.
   This lock can outlive a crashed client. Manual Git commands bypass both
   protections.
4. A second pool write transaction rechecks the pending operation and
   records the outcome with its event. Only a verified successful return
   clears the session binding. A failed event write or commit rolls back
   the database changes together. A delayed result must never change a
   replacement lease.

Git and SQLite cannot roll back together. For example, a switch to the
base branch can succeed just before the client dies, leaving `releasing`
in the database. Keep the reservation, markers and locks. Confirm the
previous client and Git processes have stopped, resolve the cause and
use `retry` with the original session. It checks the saved direction and
the Git lock before resuming. See [recovery](troubleshooting.md).

## Git synchronization

[Readiness checks](../src/domain/readiness.bend) use local snapshots.
For a fetching repository, preflight checks the effective remote identity,
base upstream and unpublished base commits against local tracking data.
The [remote helper](../src/git/remote.bend) hashes the effective fetch URL
after removing user information from URLs with `://`. It resolves local
paths relative to each clone. A mismatch stops the operation.

- `on-book` fetches on booking. Its offline return still validates tracking
  and remote identity locally. `both` fetches in both directions. `none`
  skips fetching and preserves any remote binding for later checks.
- [Sync](../src/git/sync.bend) fetches only the configured base with an
  explicit refspec and a 120-second timeout. It checks readiness again,
  fast-forwards to the exact inspected commit with autostash disabled
  and ignored files protected, then verifies the branch, HEAD, base and
  tracking tip. Failures use fixed reason codes in place of raw Git output.
- A [return](../src/application/return.bend) checks cleanliness before
  switching to base. A transient Git lock can trigger repeated read probes
  within one 500 ms window across all stages. The client rechecks the
  checkout, Git directory and marker identities. It never repeats a Git
  mutation in that polling loop.
- [Policy changes](../src/application/policy.bend) share the setup and
  expansion lock, require the repository's rooms to be unreserved and
  hold their marker locks through the update. A pending operation therefore
  keeps its original policy.

## Storage and inspection

The [registry](../src/storage/registry.bend) uses SQLite WAL in
`.repo-pool-bend/pool.db`. The current user must own the data directory
with mode `0700`. Use independent clones on a local filesystem. Linked
worktrees, relocation and deregistration are unsupported.

Ordinary commands, including `status`, can [upgrade schemas](../src/storage/schema.bend)
1–4 to 5. The client rechecks the version under a writer lock. Upgrades
preserve leases, history and sync behavior, including local-only version 1
repositories. Import commits the upgrade with the imported data. Import
and policy previews leave the old schema intact. Clients that lack schema
5 support cannot reopen the upgraded pool. See [installation and upgrades](installation.md).

[Full status and ordinary doctor](../src/application/views.bend) inspect
up to four rooms per batch without fetching. Only the coordinator uses
the pool connection. It joins workers and projects rows in candidate
order. Refs and leases can change between probes, so the view is advisory.
`status --fast` uses one reservation query and skips per-room probes.

Set `REPO_POOL_INSPECTION_WORKERS=1` or `2` to lower the native limit.
Without working `setpriv --pdeathsig`, inspection falls back to one worker
and a Git probe can survive interruption. Even with the guard, Linux only
covers the direct probe once the signal is armed.

## What BendTT verifies

- The [24 reservation laws](../proofs/LAWS.bend) include lease identity
  through release and the phase encoder/decoder round trip. The
  [proofs](../proofs/PROOF.bend) also cover event selection, automatic
  search termination and omission of the optional token column from
  public lease and history projections.
- [Session proofs](../proofs/SESSION_PROOF.bend) exclude another search
  with a saved snapshot, establish reuse of identical verified claims,
  reject foreign sessions and characterize binding retention on completion.
- [Git decision proofs](../proofs/SYNC_PROOF.bend) show how local and
  tracking problems prevent readiness and how mismatched branch, HEAD,
  base or upstream values fail verification.

These results assume accurate snapshots, a unique session slot per key
and atomic commits. They establish properties of pure functions and query
builders. They cannot establish actual JSON contents, SQLite durability,
process ordering, lock behavior or Git outcomes. The SQLite binding calls
external code, so checking the entire CLI with Bend can report
`SOME PROOFS FAIL`. Use [the model and integration checks](../CONTRIBUTING.md)
for their respective scopes. In particular, see the [session integrity](../tests/session-integrity.sh),
[concurrent fetch](../tests/fetch.sh) and [crash and contention](../tests/integration.sh)
fixtures.
