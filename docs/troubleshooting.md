# Troubleshoot a booking or return

Keep the original pool, session and reservation. Stop work in the affected
room and confirm the previous client and all its Git processes have exited
before attempting recovery. Never delete locks, copy markers, reset a clone
or discard files to free a room. A stale heartbeat never transfers ownership.

## Check the pool and room

Use the [same client](installation.md) that made the booking. Even reading
status with a newer client can upgrade an older database. Replace `repo-0`
with the room reported by your command or shown in the table.

```sh
git inn doctor --json
git inn status --table
git inn status repo-0
git inn history repo-0 --details --include-heartbeats --limit 0
```

Check the root, database path and time zone. If the root is wrong, use
[explicit pool selection](pools.md#pool-discovery). Doctor checks SQLite
integrity, foreign keys, missing clones, interrupted operations and stale
bookings. On health issues it prints `healthy=false` and issues on stdout,
exits 4 and leaves bookings in place. In a sandbox, also check
[local access](integrations/sandbox.md) with `git-inn doctor --sandbox`.

For session commands, `--json` puts structured errors on stderr. Read
`error.code` and check `error.details` for `checkout`, `reason`,
`reservation_active` and `next`. Compare with `lease.error` in status and
`error` in history. A blocked reason describes the last attempt. The room
can change between reads. Review owner names, tasks and paths before
sharing diagnostics. Keep credentials private.

## Retry a saved operation

If the booking reply was lost, repeat the same booking with the identical
task, repository and session after the original command stops. Otherwise
use the saved state to decide what to do. Resolve the cause first.
Use `retry` only for your own pending booking or return. For an interrupted
Python import, follow [import recovery](migration.md#recover-an-interrupted-import).

| Saved state | Next step |
|---|---|
| `free` | Use `book` to reserve a ready room. |
| `unavailable` | Check `note`, the path and local Git status. |
| `claiming` or `blocked` with `operation=claim` | Resolve the problem and run `git inn retry`, then `git inn resume` to confirm `claimed`. |
| `claimed` | Continue work, refresh with `resume` or return with `leave`. |
| `releasing` or `blocked` with `operation=release` | Save your work on a task branch, run `git inn retry` and confirm `free`. |

For example, after a dirty return, verify the path and owner in status.
Inspect the full working tree in the confirmed clone. The short list of
`changes` may be incomplete or empty.

```sh
git -C /work/team/repo-0 status --short --branch
```

Save the work on a task branch. Check for untracked files and any ignored
files a switch could overwrite. Once the tree is clean and Git is idle,
run `git inn retry` with the original session and confirm `free`. Git Inn
can switch back to the base branch, including before an interruption.
It leaves task branches and commits in place. Reservation commands never
stash, reset, clean, commit, push or delete branches.

## Understand common errors

| Code or reason | Next step |
|---|---|
| `no_checkout` | Check full status for occupied or unready rooms. Wait or [expand](pools.md#expand-a-pool). |
| `busy` | Wait for the competing operation to finish and recheck status. Preserve all lock files. |
| `session_conflict` | Check the existing task with `git inn room`. Finish your own booking before changing tasks. |
| `no_session`, `session_changed`, `session_ambiguous` | Verify pool, identity and ownership. Preserve unverified reservations and consult the original owner. |
| `session_stale` | Verify ownership before refreshing with `git inn resume`. |
| `claim_blocked`, `release_blocked` | Keep the booking. Resolve the reported reason and retry the saved operation. |
| `session_pending` | Check the saved operation above. A pending room cannot supply a working path. |
| `dirty_checkout` | Review all changes with the owner and preserve them before retrying. |
| `git_in_progress` | Check for active Git processes and unfinished merges or rebases. Resolve them with the owner. |
| `upstream_invalid` | Verify the configured upstream and local tracking ref for the base branch. |
| `base_ahead` | Preserve local base commits missing from the last fetched upstream. Reconcile them with the owner. |
| `remote_changed` | Check the effective fetch URL from the clone against the trusted original. Even `room` checks a bound remote under `--sync none`. |

A return briefly rechecks a top-level Git lock when it is the only issue.
The 500 ms polling window covers all return stages. Git itself may take
longer. An unfinished merge or rebase blocks immediately.

For `fetch_failed`, check connectivity, base branch and noninteractive
credentials. Review the [sync policy](pools.md#fast-forward-synchronization).
Older clients may have recorded an ambiguous identity for a local path
containing a colon. If the binding cannot be reconciled, preserve the
reservation and work. Start a separate pool with fresh clones of the
verified source. There is no automatic rebinding or booking transfer.

## Check registration and ownership

The current user must own `.repo-pool-bend` with mode `0700`. Preserve the
database and each clone's `.git/repo-pool-bend.db` marker, which doubles as
a lock. For `binding_invalid` or `binding_changed`, verify the canonical
path and original pool. Stop if ownership is uncertain.

For interrupted registration (`binding_incomplete`) or an older marker
missing its pool path (`pool_location_missing`), confirm the original
pool, path and name, then repeat the identical registration. For example,

```sh
git inn --pool /work/team pool register /work/clone-a --repo api
```

## Recover an interrupted setup or expansion

After confirming the previous process and its Git commands have stopped,
repeat the same command. Existing registrations count toward the target.
If no registered clone is available to identify the source, supply the
original address with `pool expand to N --source ADDRESS`.

Before moving a verified clone into place, the client binds its marker
and records the intended repository, room, commit, file identities and a
random identifier in the private pool database. If registration fails
after the move, `error.details.path` identifies the preserved directory.
Retrying registers that same clone only after checking the directory,
Git directory, marker, pool binding, remote, base commit, upstream and
clean working tree. Registration removes the pending record in the same
transaction. No fetch or branch switch is needed for this recovery.

A replacement directory, copied marker or mismatched binding blocks
recovery. For `path_conflict` or `publication_changed`, inspect the path
and preserve any work before retrying. Do not copy markers, reset files
or register a directory based on its name. For a clone published by an
older client without a pending record, independently verify its origin,
base, clean state and pool ownership before explicitly running
`git inn --pool POOL pool register PATH --repo REPO`. If ownership is uncertain,
leave the directory untouched. Failed staging directories under
`.repo-pool-bend/clone.*` are left for inspection.
