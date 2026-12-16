# Set up and inspect a pool

Use the [current source build](installation.md) for these examples. Check
`git inn --version --details` and `git inn -h` for the commit and commands.
For the published 0.7.0 binary, use the [tagged guide](https://github.com/bazer/the-git-inn/blob/v0.7.0/docs/guide.md).
Before opening an older pool, finish bookings with the original client and
[back up the pool and clones](installation.md#back-up-and-restore-a-pool).
Even `status` can upgrade an older schema beyond another client's support.

Choose a local filesystem and independent, trusted clones. Git can run
local hooks. Never share clones between pool managers. Linked worktrees,
relocation and deregistration are unsupported.

## Create a pool

From the parent directory, choose a new directory and a trusted source.

```sh
git inn --pool ./team-pool pool create https://github.com/bazer/the-git-inn.git 3 --repo backend
cd team-pool || exit 1
git inn pool
git inn doctor --json
```

Check the three paths and settings in `pool`, then confirm health, root,
database path and time zone with `doctor --json`. For your first booking,
see [Getting started](getting-started.md).

Choose the destination with `--pool` or `REPO_POOL`. Otherwise the client
uses a directory named after the repository in the current directory. The default
repository name is the source basename without `.git`. Use `--repo NAME` for
a different name or a source with spaces. Defaults are `--base-branch main`,
`--remote origin` and `--sync on-book`. Choose `both` or `none` explicitly
when needed. With `none`, creation still binds a source for cloning.
Booking skips fetching, but `room` still verifies a bound remote.

Supply a trusted local path or Git address without embedded credentials,
query or fragment. Use a Git credential helper or SSH agent. Choose a total
of 1 to 1000 rooms per repository. Omit the count for one room.
Repeating a request counts existing registrations toward that total.
Each room has an independent object store, working tree and marker.
Creation verifies the branch and tracking configuration, registers
each successful clone and reports canonical paths and health. Use `--json` for scripts.
Use `book`, `resume` and `leave` with a stable session identity after setup.

## Pool discovery

[Discovery](../src/application/discovery.bend) checks these locations in order.

1. `--pool PATH`, where the directory contains `.repo-pool-bend`.
2. The directory named by `REPO_POOL`.
3. The nearest directory containing `.repo-pool-bend/pool.db`, starting from
   the physical working directory and walking towards the filesystem root.
4. The marker in the current Git clone. The pool must confirm its ID, the
   checkout name and the canonical path before a schema upgrade can run.

An invalid explicit choice stops the command. Creation has its own
[destination rules](#create-a-pool). To initialize a pool during
registration or import, supply `--pool PATH`. Use the same option when a
clone sits inside a different pool's directory.

For use outside the pool, run `export REPO_POOL="$PWD"` at its root.
Use `unset REPO_POOL` to resume automatic discovery.

## Register existing clones

As an alternative to creation, start with the following independent clones.
Here `clone-a` and `clone-b` track the same project and `site` tracks another.

```sh
git inn --pool /work/team pool register /work/clone-a --repo api
git inn --pool /work/team pool register /work/clone-b
git inn --pool /work/team pool register /work/site --repo web
git inn --pool /work/team pool
```

Room names come from directory names or `--name NAME` and must be unique.
Repeating an identical registration is safe.
Use `--repo` for the first registration, to add a group or to choose
among several. New groups default to `main`, `origin` and `on-book`.
Use `--sync none` for a local-only project. Existing groups retain their
settings. Check the names and paths in `pool`. When booking, choose the
group with `--repo api` or `--repo web`. The remaining session commands
use the saved choice.

## Expand a pool

Use the first command inside the single-repository pool created above or
the second for the registered API clones.

```sh
git inn pool expand to 6
git inn --pool /work/team pool expand to 6 --repo api --json
```

With two rooms, `git inn pool expand to 3` adds one. In a multi-repository
pool choose the repository with `--repo`. The target
counts every registered room for that repository, including occupied and
unavailable rooms. A missing occupied room appears in `unavailable` and
keeps its reservation. Equal or smaller targets leave all rooms in place.
Growth skips every registered name and path across the pool, including
aliases. It starts at `repo-0` under the pool root and preserves the
repository's base, remote name and sync policy.
For example, growing from three to six adds `repo-3` through `repo-5`.

The client checks the effective fetch URL of a bound clone against the
stored identity. If it cannot find a safe match, pass `--source ADDRESS`.
The client checks the syntax of an explicit source before any schema
upgrade, even when the pool already has enough rooms. To add rooms, the
source must match the stored identity. Older local-only
repositories without a registered identity cannot be expanded safely.
Use `pool create` with a new repository name and independent rooms.

Setup and expansion share a separate SQLite lock in `rooms.db`. A competing
command waits up to five seconds, then reports `busy`. Retry after it finishes.
Each addition commits separately. As with setup, retry after a failed clone
or interruption. If a path conflict stops progress, check the reported path
before retrying. Never delete existing work to make room. Errors include the
failed path, prior total and paths added so far in `error.details` for clone
or registration failures. The JSON report lists the resulting total,
added paths, unavailable rooms and health issues.
Health issues return exit code 4 and leave successful additions in place.

See [interrupted setup](troubleshooting.md#recover-an-interrupted-setup-or-expansion)
if any rooms are missing after a failure.

## Fast-forward synchronization

Use `--sync POLICY` on `pool create`, `pool register` or `pool import`
for a new repository.

| Policy | Booking | Return |
|---|---|---|
| `on-book` (default) | Fetch and fast-forward | Check locally and return to base |
| `both` | Fetch and fast-forward | Fetch and fast-forward |
| `none` | Check locally | Check locally and return to base |

An offline `on-book` return still checks the remote identity, upstream and
unpublished base commits against local tracking data. The next booking must
fetch successfully. Recovery follows the policy for the saved operation.
The CLI translates older policy names without changing when a repository
fetches. Repositories from schema 1 remain local-only. Upgrade all clients
together before changing a policy.

For an existing repository, return all its rooms, then preview the change.
This example lets a repository using `both` accept offline returns.
Run the second command only if the preview matches your intent.

```sh
git inn pool set-sync on-book --repo backend --dry-run
git inn pool set-sync on-book --repo backend
```

To fetch on both booking and return later, run
`git inn pool set-sync both --repo backend`. JSON reports
`repository`, `old_sync`, `new_sync`, `dry_run` and `changed`. Preview performs
the same checks without saving the policy or upgrading the schema. Only a
committed change sets `changed` to true. Repeating the current policy is safe.

The command checks each room's marker. For a change to any fetching policy,
it verifies the effective fetch identity, local base branch, upstream and
local tracking data in every registered clone. It never fetches, switches
branches or changes files in the working tree. Repair mismatched remotes or
tracking and preserve unpublished base commits before retrying. An unbound
local-only repository cannot enable fetching this way. Use `pool create`
with a new repository name and fresh clones.
Switching a bound repository to `none` keeps its remote binding for later use.

A held, blocked or interrupted reservation prevents a change. Inspect
`status` and follow [recovery](troubleshooting.md) with the original owner. Finish any
interrupted setup or expansion first. The command shares the setup and
expansion lock and holds the selected checkout locks through the update.
If a competing operation reports `busy` or the registry changes during
validation (`repo_changed`), wait for it to finish and preview again.
Other repositories keep their policies and reservations.

The first bound clone establishes the effective fetch URL. SSH and HTTPS
addresses are distinct. Relative local paths resolve from each clone.
Changing a bound remote can cause `remote_changed` even for `room` under
`none`. An unbound local-only clone can have no remote.

Booking selects a clean room on the local base with no Git operation in
progress. With fetching enabled, Git Inn checks the upstream and local
tracking data before booking. It saves the reservation before fetching
only the base branch (120-second timeout). Git can only fast-forward to
the verified commit. Completion requires HEAD, base and tracking ref to
agree. A failed fetch keeps the room reserved. Follow
[recovery](troubleshooting.md) with the original session.

## Status and history

```sh
git inn status
git inn status --fast
git inn status repo-0
git inn history --repo backend
git inn history --details --include-heartbeats --limit 0
```

Replace the room and repository names with entries from `git inn pool`.
Use `git inn room` for your own booking. Inventory and availability need
no session. Native full status and ordinary doctor can inspect up to four
rooms concurrently. Set `REPO_POOL_INSPECTION_WORKERS=1` for serial reads
or `2` for a lower limit.

`git inn status --fast` lists reservations from SQLite. It skips per-room
Git commands and marker checks. JSON marks `git.readiness` as `unchecked`
and reports `unreserved` for a checkout without a lease. Its files may be
dirty or missing. Use full status to inspect readiness. Booking still runs
all checks independently.

Use `--repo`, `--stale-minutes`, `--details` and `--watch` with either status mode.
Fast watch labels every refresh and keeps the same reservation-only detail
fields.

`status` never fetches. The `git.ahead` and `git.behind` fields compare the
base branch with the last fetched upstream, even on a work branch. They are
`null` without tracking. The `lease.pulled_at` field records a successful
booking with synchronization enabled. History records the commit in `head`. Values may
change between reads. After 60 minutes without an update, or the threshold
set with `--stale-minutes N`, `stale` becomes true. Leases never expire
automatically.

`history` returns the latest 30 final events, newest first. Filter by checkout
name, `--repo` or `--owner`. Use `--limit 0` for all matching events, the default
in watch mode. `--before N` selects sequence numbers smaller than N before
applying the limit. N must be a positive integer no greater than
9223372036854775807. Add `--details` for intermediate events or
`--include-heartbeats` for heartbeat events.

## Terminal views

```sh
git inn status --watch
git inn history --watch --interval 1
git inn status --details --width 100
git inn history --before 25 --limit 10 --json
git inn doctor --json
```

Status and history default to tables in a terminal and JSON when piped or
redirected. Choose `--json` or `--table` explicitly to override that behavior.
Unless you specify `--json`, setting `--width` (40–4096) or
`--color auto|always|never` selects a table. Automatic color respects
`NO_COLOR` and `TERM=dumb`. Details include the changed filenames for
`dirty_checkout`. An asterisk next to the state indicates a stale heartbeat.

In pools with multiple repositories, `status` gives the room and repository
separate columns. Use `status ROOM` for the path, current changes and next
step. For a blocked return the reason describes the failed attempt, even
if the working tree has changed since then.

Use `--time-zone Europe/Madrid` on `pool create` to select a [time zone](../src/terminal/zone.bend).
Use `--name NAME` to name the new pool. UTC is the default.
At 100 columns or wider the table shows local times, applying the UTC offset at each event.
The database, JSON and details retain UTC. Sequence numbers distinguish
events during a repeated hour when daylight saving time ends.

[Watch mode](../src/terminal/watch.bend) requires a terminal on both input and output.
The refresh interval is in seconds and defaults to 3, with a minimum of 0.1.
Status includes recent history when space permits. History follows incoming
events until you move the selection. An open detail view keeps its snapshot
and scroll position while new data arrives. The [history reader](../src/terminal/history.bend)
keeps a page of recent events and fetches new sequence numbers on refresh.
When browsing, it reads a page on each side of the selection. Enter retrieves
the selected event's public details. Home and End reach the first and last
matching event, including when you set a limit or a sequence cursor.

| Key | Action |
|---|---|
| ↑ ↓, Page Up, Page Down | Move the selection or scroll through details |
| Home, End | Jump to the start or end |
| Enter, Esc | Open with Enter, return with Enter or Esc |
| `d` | Toggle intermediate events in history |
| `l` | Follow the latest events |
| `q` | Quit and restore the terminal |
