# The Git Inn user guide

This guide follows the Stage 11 source tree. Using a published 0.7.0 binary?
Read the [0.7.0 guide](https://github.com/bazer/the-git-inn/blob/v0.7.0/docs/guide.md).
Finish all bookings with the original client and back up the pool and clones
together before upgrading. An old reservation without a verified session
remains occupied.

Start with the [local example](../README.md#session-example-for-scripts).
Run `git inn -h` for short help, `git inn help commands` for the full index
and `git inn help pool create` or `git inn pool create -h` for one command.
Help works outside a pool.

| Question | Command |
| --- | --- |
| Where am I working? | `git inn room` verifies this session's booking. |
| What's available? | `git inn status` checks bookings and Git readiness. |
| What's configured? | `git inn pool` lists repositories, settings and registered paths, including missing rooms and empty groups. |

The last two commands need no session. A booking changes availability
while the configured inventory stays the same.

## Requirements

The Git Inn has been tested on Linux with
[Bend 2.0.41](https://github.com/bendlang/bend/releases/tag/v2.0.41),
Git 2.56.1, GNU coreutils (including `test`, `stat`, `realpath`, `head` and `date`), `find`,
util-linux `flock` and the system `libsqlite3` with JSON support. Details and watch mode use
`json_pretty`, available in SQLite 3.46 and later. Time zones other than UTC
require `tzdata` under `/usr/share/zoneinfo`. Watch mode uses Linux `/proc`
and `stty`.

For parallel native inspection, put util-linux `setpriv` with `--pdeathsig`
support and coreutils `true` on `PATH`. If the capability check fails, full
status and ordinary doctor inspect one checkout at a time without parent-death
cleanup. See [inspection limits](stage-9-inspection.md#interruption).

On the first run or build, Bend downloads packages for
[SQLite](https://github.com/paymog/bend-kit/tree/main/sqlite),
[terminal text](https://github.com/paymog/bend-kit/tree/main/tty), Unicode,
[processes](https://github.com/paymog/bend-kit/tree/main/process),
[file metadata](https://github.com/paymog/bend-kit/tree/main/files) and
[SHA-256](https://hub.bend-lang.com/n/hhefesto-sha2).
Direct imports pin content hashes. Bend also resolves versioned imports
inside those packages. Keep the populated `~/.bend/lib` directory for
offline builds with the same compiler and dependencies. See the
[package inventory and offline build check](stage-9-dependencies.md).
The installed executable needs neither that cache nor network access to
download packages.

Run the following commands from the repository root.

| Command | Purpose |
|---|---|
| `./git-inn --help` | Run [main.bend](../src/main.bend) from source in the caller's working directory. |
| `make build` | Compile the standalone executable at `bin/git-inn`. |
| `make install` | Build and install it at `~/.local/bin/git-inn`. |
| `make install PREFIX="$HOME/tools"` | Install under a different prefix. Use `DESTDIR` for staged packaging. |

The launcher and Makefile prefer `.tools/bin/bend` when present and otherwise
use `bend` on `PATH`. Native builds need Clang 14 or newer and Linux C
development files. Make also looks for Clang in `.tools/bin`. Running watch
mode from source requires C development files for the signal handler.
Local tools and build outputs are excluded from Git.

Add the installation directory to `PATH` to use `git inn`. Run `git inn -h` or
`git-inn --help` for built-in help. Git handles `git inn --help` itself and may
look for a manual page.

## Shell completions

From a trusted checkout matching your installed version, copy the
[completion files](../completions) together. This step is optional and
independent of `make install`.

```sh
mkdir -p "$HOME/.local/share/git-inn/completions"
cp completions/* "$HOME/.local/share/git-inn/completions/"
```

Run the line for your shell in the current session. For future sessions
you can add it to your own shell startup file.

- **Bash** — Load Git's Bash completion first, for example with
  `source /usr/share/bash-completion/completions/git`. Then run
  `source "$HOME/.local/share/git-inn/completions/git-inn.bash"`.
- **Zsh** — Initialize the standard completion system with
  `autoload -Uz compinit && compinit` if needed. Then run
  `source "$HOME/.local/share/git-inn/completions/git-inn.zsh"`.
- **Fish** — Run
  `source "$HOME/.local/share/git-inn/completions/git-inn.fish"`.

Try Tab after `git inn --pool "my pool" pool set-sync on` or
`git-inn book "my task" --ses`. The adapters use Git's subcommand hooks
or, in Fish, add a rule specific to `git inn`. Git keeps its other
completions. All three pass completed words over a pipe to a static
helper requiring Bash 4 or newer at `/bin/bash`. The helper never runs
Git or Git Inn, reads a pool or contacts a remote. Type your own paths,
session names and other free text. For `maintenance remove`, type
each checkout, full ref and tip yourself. After each complete triple, Tab
offers `--dry-run` and `--apply` until you choose one. For `room`, choosing
`--path` hides `--json` and vice versa. The shell's own history and
autosuggestions are separate. Use `git inn -h` for help.

To update, copy the files again and start a fresh shell. To remove them,
delete any source line you added, remove the copied files and start
a fresh shell. Leave Git's own completion enabled.

## Identify a build

`git inn --version` prints one line, `git-inn X.Y.Z`, using [VERSION](../VERSION).
Run `git inn --version --details` to see the full commit, Bend compiler
version and latest supported database schema. Compare the release number
with the tag without its leading `v` and the commit with
`git rev-parse 'vX.Y.Z^{commit}'` in a clone with the release tag.

The launcher reads HEAD from its own checkout. Native builds embed that
identity at compile time. The commit identifies the base revision, including
when there are uncommitted changes. A source archive or build without
readable Git metadata reports `commit unknown`. Running the binary in
another repository never changes it. Use `make check-version` in a Git
checkout to exercise both forms, including a copy without Git metadata.

## Pool discovery

[Discovery](../src/application/discovery.bend) checks these locations in order.

1. `--pool PATH`, where the directory contains `.repo-pool-bend`.
2. The directory named by `REPO_POOL`.
3. The nearest directory containing `.repo-pool-bend/pool.db`, starting from
   the physical working directory and walking towards the filesystem root.
4. The marker in the current Git clone. The pool must confirm its ID, the
   checkout name and the canonical path before a schema upgrade can run.

An invalid explicit choice stops the command. Creation has its own
[destination rules](#set-up-an-agent-pool). To initialize a pool during
registration or import, supply `--pool PATH` explicitly. If a clone sits inside
another pool's directory, use `--pool` to select the intended pool. Run
`git inn doctor` to see the selected root, database path and time zone.

The Git Inn keeps the database paths, marker names and environment variables
from its predecessor, Repo Pool in Bend. This lets the renamed executable
recognize existing reservations and locks. An older marker may lack the pool
path. If you see `pool_location_missing`, repeat the original registration with
the correct pool and checkout name. The existing lock file and lease survive.

```sh
git inn --pool /path/to/pool pool register /path/to/clone --repo backend --name c1
```

## Agent instructions

Run `git inn --pool '/work/team pool' instructions --repo backend` to print
a short English guide. Review it before copying it into your project.
The command writes only to stdout and leaves existing files alone.
[The example](../AGENTS.example.md) uses placeholders for the pool and
repository. Generated commands quote the canonical pool path for a POSIX
shell and select the repository explicitly. This keeps them usable from
fresh shells even if `REPO_POOL` points elsewhere.

If you omit `--repo`, the pool must have exactly one repository. A stable
session identity is required when you use the printed booking commands.
The guide contains neither your session identity nor any credentials.
Scripts use the same session commands as people.

## Session commands

Use one stable, unique name per worker across shells. The client checks
`--session NAME` first, then `CODEX_THREAD_ID`, then `GIT_INN_SESSION`.
Outside a Codex thread, for example, run `export GIT_INN_SESSION=pilot-red`
in each shell for that worker. Avoid account-wide defaults. The session
name appears as the public owner. Never put secrets in it or in tasks.
Anyone who can access the private pool has access to its credentials.

In a terminal, `git inn` and `git-inn` show the same short results. Paths
appear on a separate line and wrap at the terminal edge. If a path contains
terminal controls, use JSON for the exact value.

```console
$ git inn book "Implement history pagination"
Booked repo-0 (claimed)
/work/team pool/repo-0
$ git inn resume
Resumed repo-0 (claimed)
Branch: main
/work/team pool/repo-0
$ git inn leave
Returned repo-0 (free)
```

For `book`, `room`, `resume`, `leave` and `retry`, use `--json` for JSON output.
Pipes and file redirection also select JSON. Errors go to stderr in the selected
format. This script checks the working directory and return status.

```sh
git inn book "Implement history pagination" --json >/dev/null || exit 1
workdir=$(git inn room --path) || exit 1
git -C "$workdir" status --short --branch
git inn leave | jq -e '.status == "free"'
```

Among session commands only `book` accepts `--repo NAME`. Supply it when
choosing among several repositories, for example `git inn book "Fix login" --repo api`.
The other commands use the saved repository. Work in the absolute path shown
by `book` (the `path` field in JSON). A repeated booking for the same task
returns the same room. A different task or repository gives `session_conflict`.
If another booking is still running, wait for it to finish before retrying.

`resume` records a heartbeat and reports the current branch or
`detached HEAD` (null in JSON). Save work on a topic branch before `leave`.
Look for `free` on success (`status=free` in JSON). If a claim or return is
blocked or interrupted, inspect status and resolve the cause. Confirm the
previous CLI and Git processes have stopped. Run `git inn retry` with the
same session. It retries
only the saved operation and prints `Booked` or `Returned` on success in a
terminal. A missing binding cannot authorize a change.
Preserve unverified reservations and consult the original owner.

The first booking creates a private `sessions` table in the pool database
after any [schema upgrade](#storage-and-concurrency). Its row commits with
the lease and is deleted in the successful return transaction.
Per-session SQLite lock files under
`.repo-pool-bend` stay in place to serialize concurrent bookings. Git
mutations also hold a Linux file lock on the marker so an orphaned Git
process can block recovery after the CLI dies.

## Set up an agent pool

```sh
git inn --pool "/work/agent pool" pool create https://github.com/bazer/the-git-inn.git 3
cd "/work/agent pool" || exit 1
export REPO_POOL="$PWD"
git inn doctor
git inn instructions
git inn book "Review a change"
```

Choose the destination with `--pool` or `REPO_POOL`. Otherwise the client
uses a directory named after the repository in the current directory. The default
repository name is the source basename without `.git`. Use `--repo NAME` for
a different name or a source with spaces. Defaults are `--base-branch main`,
`--remote origin` and `--sync on-book`. Choose `both` or `none` explicitly
when needed. Even with `none`, creation binds a source for cloning. Local
reservation operations still skip all remote checks.

Supply a trusted local path or Git address without embedded credentials,
query or fragment. Use a Git credential helper or SSH agent. Choose a total
of 1 to 1000 rooms per repository. Omit the count for one room.
Repeating a request counts existing registrations toward that total.
Each room has an independent object store, working tree and marker.
Creation verifies the branch and tracking configuration, registers
each successful clone and reports canonical paths and health. Use `--json` for scripts.
Use `book`, `resume` and `leave` with a stable session identity after setup.

### Recover an interrupted setup or expansion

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

## Expand a pool

```sh
git inn pool expand to 6
git inn --pool "/work/agent pool" pool expand to 6 --repo backend --json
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

## Checking sandbox access

See the [isolated booking trial](sandbox.md) for a least-privilege Linux example.

Run the installed executable in the same environment as the planned operation.
Use the same [session identity](#session-commands) as for booking.

```sh
git-inn doctor --sandbox
git-inn --pool "/path to/pool" doctor --sandbox --session example --json
git-inn doctor --sandbox --probe-remote
```

The default check stays local. It checks pool discovery, execution of
`git` and `flock`, session identity, SQLite writer access and
each registered clone's marker and local Git access. SQLite needs write
access to the database, marker and their containing directories.
Each writer probe rolls back immediately.
Diagnosis never upgrades the schema, books a room, fetches or updates refs.
It does not test a branch switch or guarantee that a later write will succeed.

Only `--probe-remote` runs `git ls-remote`. Each eligible clone needs a
matching marker, a working local Git checkout and the registered fetch
identity. The probe checks the base branch with a five-second timeout per
clone. It disables credential helpers and prompts and uses SSH batch mode
with strict host key checking. Check network permissions, host keys and
noninteractive credentials if it fails. Local-only repositories skip this
step. As with synchronization, use trusted clones and Git configuration.

Terminals show text. With `--json`, stdout contains `healthy` and a `checks`
array. Each entry has `capability`, `checkout` (empty for general checks),
`status` and `remedy`. A status of `denied` means an access check failed.
A missing, busy or otherwise unusable resource is `unavailable`. Either
sets `healthy=false` and exits with code 4. A skipped probe is `untested`,
including when no rooms are registered. Successful probes report `ok`.
The report omits paths, session values, URLs and raw Git diagnostics.

## Finding the active checkout

For multiple clones of one upstream, see the [T3 Code example](t3.md).

Run `git inn room` from the pool root or a registered checkout.
It uses the [session identity](#session-commands) even when the current
directory belongs to another worker. A lookup never books, updates a
heartbeat, migrates the database or fetches. In a terminal, read the
branch and path and use a command such as `cd '/work/team pool/repo-0'`.

An executable cannot change its parent shell's directory. In Bash you
can run `source completions/inn-cd.bash` from a trusted source tree,
then run `inn-cd` in the selected pool. It leaves Git and shell profiles
alone. For scripts, capture the verified path in `dir`. The `&&` runs
`cd` only on success, quotes preserve spaces and `--` ends option parsing.

```sh
dir=$(git inn room --path) && cd -- "$dir"
```

`--path` prints the verified absolute path followed by one newline, preserving
spaces and Unicode. Paths with terminal controls, Unicode line or paragraph
separators or bidirectional formatting controls give `unsafe_path` (exit 4).
Use `room --json` for the exact value. Combining `--path` and `--json` gives
`usage` (exit 2).

For structured output use `room --json` or redirect `room`.

```json
{
  "checkout": "repo-0",
  "path": "/work/the-git-inn/repo-0",
  "repository": "bazer/the-git-inn",
  "branch": "stage-7",
  "base": "main",
  "state": "claimed"
}
```

`path` is the canonical checkout root. `branch` is null for a detached HEAD.
`base` is the configured local base branch. For standard github.com HTTP(S),
Git, SSH and `git@github.com:owner/name.git` fetch addresses, `repository`
is the owner and repository name without the optional `.git` suffix.
Local paths, unrecognized addresses and URLs containing credentials use
the pool's repository name. The response omits URLs and reservation tokens.

For a repository with a registered remote identity, the lookup checks the
same effective fetch URL it uses to derive the name. A changed, missing or
unverifiable remote (including output exceeding 512 bytes) gives
`remote_changed` (exit 4). An unbound local-only repository can have no
remote and still returns its pool name. A missing checkout, noncanonical
path, missing marker or marker belonging to another pool gives
`binding_invalid` (exit 4). These failures return no working directory.

Use the path only on success. Shell command substitution strips trailing
newlines, so use the single-line form when passing a path to Git in a shell.
For paths rejected by this mode, use a JSON parser that passes the exact
string directly to the child process.

```sh
workdir=$(git inn room --path) || exit 1
git -C "$workdir" status --short --branch
```

Failures print an error on stderr and leave stdout empty. A missing
identity gives `usage` (exit 2). A missing booking (`no_session`), duplicate
binding (`session_ambiguous`), mismatched reservation (`session_changed`)
or heartbeat older than 60 minutes (`session_stale`) gives exit 3.
Verify ownership before using `resume` to
refresh a stale heartbeat. A claiming, releasing or blocked room gives
`session_pending` (exit 4), even if stale. Inspect status before retrying.
A failed path or marker check also prevents selection. The result is a
snapshot. Repeat the lookup when the booking changes.

## Choosing a checkout

Register trusted independent clones by their roots. Git may run local hooks.
Use an explicit destination and repository name for the first registration.

```sh
git inn --pool /work/team pool register /work/clone-a --repo api
git inn --pool /work/team pool register /work/clone-b
git inn --pool /work/team pool register /work/site --repo web
git inn --pool /work/team pool
git inn --pool /work/team book "Fix login" --repo api
```

Room names come from directory names or `--name NAME` and must be unique.
Repeat an identical registration safely. Use `--repo` to introduce another
group or select among several, even if you have a booking. New groups
default to `main`, `origin` and `on-book`. For a local-only repository
use `--sync none`. Registration preserves existing settings.

`book` skips busy or unready clones. Once it saves a reservation it stops
searching, even if the fetch fails. Inspect `git inn status repo-0` for
one room's details. Follow [recovery](#recovery) for a blocked booking.

Booking requires a clean checkout on the local base branch with no Git
operation in progress. A return checks the working tree and may switch back
to the base branch. Work branches and their commits remain available.
Reservation commands never stash, reset, clean, commit, push or delete branches.
Changes, untracked files and ignored files that a switch would overwrite can
block a return.

When a top-level Git lock such as `.git/index.lock` is the only obstacle,
`leave` checks again at 20 ms intervals. One 500 ms window
starts at the first return inspection and covers all stages, including
checks after a branch switch or fetch. Git commands and process startup
can take longer. The client keeps the checkout gate, leaves the pool
writer available and never removes locks or repeats a Git mutation.

If the lock clears, the client checks the reservation, checkout identity
and Git readiness again. An unfinished merge or rebase blocks immediately.
A persistent lock reports `git_in_progress`. If the return blocks or stops
midway, keep the reservation and follow [recovery](#recovery) with the
original session (`retry`).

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
fetches. Version 1 repositories remain local-only. Upgrade all clients
together before changing a policy.

Return all rooms in the selected repository, then preview and apply the change.

```sh
git inn pool set-sync on-book --repo backend --dry-run
git inn pool set-sync on-book --repo backend
```

To restore fetching on both booking and return later, run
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
`status` and follow [recovery](#recovery) with the original owner. Finish any
interrupted setup or expansion first. The command shares the setup and
expansion lock and holds the selected checkout locks through the update.
If a competing operation reports `busy` or the registry changes during
validation (`repo_changed`), wait for it to finish and preview again.
Other repositories keep their policies and reservations.

The first clone determines the repository's fetch remote.
[Remote identification](../src/git/remote.bend) asks Git for the effective fetch URL
and stores a SHA-256 hash. It removes user information before the hostname
in URLs containing `://`. The path, query and fragment remain part of the
identity. SSH and HTTPS addresses are distinct. A changed remote produces
`remote_changed`. Local paths (including `../remote:main.git`) are resolved from each clone.
A colon before the first slash can introduce an SCP-style address.

Pools created with older clients may have stored an ambiguous hash for a
local path containing a colon. A mismatch stops registration or sync without
rewriting the binding. Stop using the affected repository and verify each
remote from its clone. Preserve all reservations, work and original markers.
For a fresh start, create a separate pool with new clones of the verified
remote. Keep any held checkout reserved until its owner has saved their
work and the original binding has been reconciled. There is no automatic
rebinding or transfer of leases.

1. Before a claim, the client checks the configured upstream and the local
   tracking reference. Incorrect tracking produces `upstream_invalid`. Local
   base commits missing from the last fetched upstream produce `base_ahead`.
   Both prevent a new reservation.
2. After recording the intermediate state, [sync](../src/git/sync.bend) fetches only
   the base branch with an explicit refspec and a 120-second timeout. A
   release also checks the clone before switching branches.
3. After the fetch, the client repeats the checks. Git may only fast-forward
   to the verified commit. Automatic stashing is disabled and ignored files
   are protected from overwrites.
4. Completion requires HEAD, the base branch and the tracking reference to
   agree with the expected commit. A failure retains the lease. Look for its
   code in `error.details.reason`, `lease.error` in status or `error` in history.
   The client discards raw Git output.

## Terminal views

```sh
git inn status --watch
git inn history --watch --interval 1
git inn status --details --width 100
git inn history --before 25 --limit 10 --json
git inn doctor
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

## Status and history

Full native status and ordinary doctor inspect up to four checkouts
concurrently when the [host supports it](#requirements). Set
`REPO_POOL_INSPECTION_WORKERS=1` for serial reads or `2` for a lower
limit. Output follows the same order at every limit. The JavaScript
runtime still executes one Git command at a time. See the
[measurements and interruption behavior](stage-9-inspection.md).

`git inn status --fast` lists reservations from SQLite. It skips per-room
Git commands and marker checks. JSON marks `git.readiness` as `unchecked`
and reports `unreserved` for a checkout without a lease. Its files may be
dirty or missing. Use full status to inspect readiness. Booking still runs
all checks independently.

Use `--repo`, `--stale-minutes`, `--details` and `--watch` with either status mode.
Fast watch labels every refresh and keeps the same reservation-only detail
fields. See the [comparison](fast-status.md)
for timings and a reproducible benchmark.

`status` never fetches. The `git.ahead` and `git.behind` fields compare the
base branch with the last fetched upstream, even on a work branch. They are
`null` without tracking. The `lease.pulled_at` field records a successful
fast-forward mode claim. History records the commit in `head`. Values may
change between reads. After 60 minutes without an update, or the threshold
set with `--stale-minutes N`, `stale` becomes true. Leases never expire
automatically.

`history` returns the latest 30 final events, newest first. Filter by checkout
name, `--repo` or `--owner`. Use `--limit 0` for all matching events, the default
in watch mode. `--before N` selects sequence numbers smaller than N before
applying the limit. N must be a positive integer no greater than
9223372036854775807. Add `--details` for intermediate events or
`--include-heartbeats` for heartbeat events.

In JSON mode, errors include `error.code` and `error.message` on standard error.

| Exit code | Meaning |
|---|---|
| 0 | Success |
| 1 | Other failure |
| 2 | Arguments or configuration |
| 3 | Lock or ownership conflict |
| 4 | Git, recovery or health check failure |
| 130 | Interrupted terminal view |

## Maintenance preview

```sh
git inn maintenance
git inn maintenance --repo backend --json
```

The preview runs locally without fetching, upgrading the schema, claiming
rooms or performing cleanup. Redirection selects JSON. JSON has
a `rooms` array ordered by checkout and a pool-wide `locks` summary. The
repository filter applies to rooms. Lock names cannot reliably identify
a repository. Counts include persistent session files and the subset last
modified at least 60 minutes ago. A null count means inspection failed.
Never unlink these files, even if a lock appears idle. Another process can
still hold the original inode.

Each room shows its state, operation, last update in UTC, stale flag and
suggested next step. A heartbeat older than 60 minutes warrants contacting
the owner. It proves neither abandonment nor permission to reuse a room.
Reserved rooms skip branch inspection, including blocked operations and
claims or returns that may still have a running Git process. Confirm the
owner and all previous processes have stopped before following
[recovery](#recovery). Preserve unsaved files and unpublished commits.

For a clean, available room with verified tracking, `git.comparison_ref`
and `git.base_tip` identify the **local base** used for reachability.
`upstream` and `upstream_tip` identify the last local tracking snapshot.
The server may have moved. Each branch includes its full ref, tip, reason
and a boolean `candidate`. Only a fully merged tip outside the base and
checked-out branches qualifies for review. A changed remote, unpublished
base commits, local-only sync, incomplete history or uncertain checks leave
the comparison null and the branch list empty. Inspect `git.reason`.

The preview also withholds candidates if it detects pending ref updates,
a change of current branch, ambiguous names or terminal controls. It skips
rooms with filters, filesystem monitors, submodules or other helper settings
that could run external commands during inspection. These cases can appear
as `unavailable_or_changed`. Use trusted clones and configuration, and avoid
changing Git settings during the preview.

Repeat the preview after `pool_changed` (exit 3). Even a successful preview
can go stale immediately. Before any manual maintenance, coordinate with
owners, stop concurrent use, preserve the work and recheck reservations,
refs and upstream independently. Schema 1 lacks tracking metadata and is
rejected without migration.

### Remove reviewed local branches

In a terminal, run `git inn maintenance remove` for a fresh list. Select
one or more numbers separated by spaces, or use
`git inn maintenance remove repo-0 topic` to review one local branch.
Check each room, branch and full commit ID before confirming removal of
the branch and its reflog. Enter cancels. Numbers apply only to that
prompt. No locks are held while you decide. A new booking or changed
tip prevents removal. Remote branches remain untouched.

For automation, pipes or JSON, use `git inn maintenance --json` first.
Copy the checkout name, full local ref and full lowercase commit ID from
the preview. Keep that ID fixed through review and application. For example,
after reviewing the tip of `refs/heads/topic` in `repo-0`, set `tip` to that
ID and check the plan.

```sh
git inn maintenance remove repo-0 refs/heads/topic "$tip" --dry-run
```

If the plan matches the work you intend to remove, run the same selection
with explicit approval.

```sh
git inn maintenance remove repo-0 refs/heads/topic "$tip" --apply
```

Repeat the three arguments for each additional branch. Supply each checkout
and ref pair once. The command validates the entire argument list first.
It always prints JSON, with or without `--json`. Review the `planned`,
`removed`, `skipped` and `failed` arrays. A skip includes a reason such as
`reserved`, `tip_changed`, `unmerged` or `missing`. Skips alone exit 0.
A failed transaction or internal item failure exits 4. Each item runs
independently. Earlier removals survive a later failure or interruption.
After confirming the CLI and Git processes have stopped, inspect the
preview again. Repeat only reviewed selections with their original tips.
A previously removed branch will be skipped as missing. Preserve any locks.

Both modes take the checkout gate, check the marker and reservations,
and repeat the local preview checks for each item. Linked worktrees and
symbolic aliases to the selected ref, including root refs such as
`ORIG_HEAD`, prevent removal. The files backend and GNU `find` are required.
No fetch occurs.

Application also requires GNU `timeout` and `cat`, Bash with `pipefail`,
util-linux `setpriv --pdeathsig` and `flock`, and Git with interactive
`update-ref --stdin` transactions. Bend drives the transaction over pipes.
The supervisor sends TERM after 15 seconds and KILL one second later if
needed. If a timeout or interruption occurs, check the ref again before
retrying. Git may have committed before its final reply reached the CLI.
Git verifies HEAD, the local base, the tracking tip and the selected tip.
While Git holds the prepared transaction locks, the CLI checks that HEAD
still points directly to the expected branch and all participating branch
and tracking refs are direct. A mismatch aborts the transaction. Git removes
only the selected local ref and its reflog. Branch configuration remains.
Reference transaction hooks are disabled for this operation. Use trusted
clones where this is appropriate.

Stop manual Git operations and editor background updates before cleanup.
They bypass the gate. Git cannot atomically verify the worktree contents,
configuration, linked worktree list or pool marker alongside the ref update.
Other refs can become aliases after inspection. A ref changed and restored
to the same value before Git takes its locks can escape detection. A dry
run reserves nothing after it returns.

## Recovery

With an interactive terminal, session commands explain the failure on
standard error. Pass `--json` to keep structured diagnostics. Redirected
output selects JSON. Wait for a busy checkout
to become idle. Use `git inn retry` only for your own pending operation,
after resolving the cause and confirming the previous process has stopped.

A blocked booking or return can report the checkout,
the reason, whether a lease was active at the check and the next step.
Look for `error.details.checkout`, `reason`, `reservation_active` and `next`
on standard error. A busy checkout can change while you wait. Check status
again before acting. A lease belongs to its original owner even when stale.

On a dirty return, `changes` may include a short, sanitized list from
`git status`. Inspect the full list locally and save your work on a task
branch. A failed check can leave the list empty. Never remove a lock, move
another session's branch or discard files to clear a reservation.

`doctor` checks SQLite integrity, foreign keys, unavailable clones, interrupted
operations and stale heartbeats. Use `doctor --json` for a report on
stdout with `healthy=false`, a list of issues and exit code 4 on problems.
It leaves reservations in place.

Before retrying, verify that the previous process and all its Git commands
have stopped. Keep the original session throughout.

| Saved state | Next step |
|---|---|
| `free` | Use `book` to reserve a ready room. |
| `unavailable` | Check `note`, the path and local Git status. |
| `claiming` or `blocked` with `operation=claim` | Resolve the problem and run `git inn retry`, then `git inn resume` to confirm `claimed`. |
| `claimed` | Continue work, refresh with `resume` or return with `leave`. |
| `releasing` or `blocked` with `operation=release` | Save your work on a task branch, run `git inn retry` and confirm `free`. |

For a lost booking reply, repeat the same task and session. Never adopt a
reservation without a verified binding. Preserve the database, markers
and locks. Review task and owner text before sharing history.

## Importing legacy JSON

The [importer](../src/application/legacy.bend) accepts version 1 of the Python Repo Pool
tool's `repo-pool.json`. The .NET Repo Pool client has a separate database
format and its own checkout markers. Never share clones between the clients.
The Git Inn rejects an existing .NET ownership marker. The reverse check
is missing in the .NET client.

Preview first, even while the old client is running. The destination can
be new. Select the directory containing the old clones with `--root`.

```sh
git inn --pool /work/team pool import /work/old/repo-pool.json --root /work/old --repo backend
```

The preview checks the file, clones, remote and target without creating
or upgrading a database or writing markers. Review history counts,
conflicts, missing clones and outstanding reservations. Names come from
the `leases` object, optional `history` array and direct `vMaster-*`
directories. Symlinks and paths outside the root are unsafe. Missing
clones are unavailable.

1. Finish all bookings and resolve pending operations with the Python
   client. **Stop all legacy writers** and back up the final JSON file.
2. Preview the final file again. A first import needs a target repository
   without bookings or history. Outstanding source reservations block
   cutover because they have no verified Git Inn session.
3. Confirm the old writers have stopped with the command below. It checks
   the file again, initializes the pool and registers rooms as needed.
   Choose the correct base, remote and sync policy for a new repository.

```sh
git inn --pool /work/team pool import /work/old/repo-pool.json \
  --root /work/old --repo backend --legacy-stopped
git inn --pool /work/team doctor
git inn --pool /work/team status --details
git inn --pool /work/team history --details --include-heartbeats
```

Review results privately before booking. Use only Git Inn for these clones
from now on. Owners, tasks and timestamps survive. Original identifiers,
extra event fields and metadata stay private. History uses fresh public IDs.
Pool data commits in one transaction. Markers live in separate files.
After an interruption, confirm all processes have stopped and repeat the
cutover with identical bytes. The SHA-256 digest prevents duplicate history
while the client finishes markers. The JSON file and Git branches stay intact.

## Storage and concurrency

The [registry](../src/storage/registry.bend) stores configuration, reservations and events
in `.repo-pool-bend/pool.db` using SQLite WAL and schema version 5. Opening a
version 1, 2, 3 or 4 database, even for `status`, runs the [schema upgrades](../src/storage/schema.bend)
in a transaction. An import commits its schema upgrade together with the
imported data. A preview or rejected import leaves the old schema intact.
Existing repositories retain sync settings, active reservations and history.
Older clients cannot read the upgraded database.

The current user must own the data directory and its mode must be `0700`.
Each clone's `.git/repo-pool-bend.db` binds it to a pool and acts as its SQLite
lock. If registration stops, repeat the same
`pool register` after confirming the path, name and pool. An empty marker
reports `binding_incomplete`. A conflicting binding reports `binding_changed`.
A temporarily locked marker may report `busy`. Check the active operation
before retrying. Leave the marker in place so the lock remains effective.
Use a local filesystem and independent clones. Linked
worktrees, relocation and deregistration are unsupported.

The [service](../src/application/service.bend) holds the checkout lock throughout an operation.
[Lease handling](../src/storage/leases.bend) reads the reservation again under a write lock
and commits the change with its history event. A claim or release first saves
an intermediate state. [Git operations](../src/git/local.bend) then run outside the
pool write transaction so other clones can make progress. A second transaction
completes or blocks the operation. Git and SQLite cannot roll back together,
so a successful branch switch can leave a `releasing` state after a crash.
Manual Git commands bypass the checkout lock.

## Development and testing

Run these commands from the repository root.

```sh
make test
make verify
make mutation
make demo
make integration
make integration-native
```

- `make test` checks the [proofs](../proofs/PROOF.bend) with Bend and runs nine
  [scenario groups](../tests/tests.bend) against the [model](../src/domain/pool.bend).
  It also runs the [session scenarios](../tests/session.bend) and checks
  [error handling during cleanup](../tests/cleanup.bend).
- `make verify` also checks the proofs with the BendTT kernel. Use
  `.tools/bin/bendtt` or set `BENDTT`. Bend can build the kernel with Lean 4.34.0.
- Both targets run [192 generated histories](stage-9-properties.md).
  Run `make properties` for these alone or `make property-mutation` to
  verify failure reporting and replay against a disposable regression.
- `make demo` [simulates](../tests/example.bend) a failed fetch and recovery in
  memory without calling Git.
- `make integration` runs the CLI from source. `make integration-native` tests
  the compiled executable and a [staged installation](../tests/install.sh).
  Both suites need Bash, `sha256sum`, `jq`, `sqlite3` and Python 3.
  The interruption test also needs working `setpriv --pdeathsig`
  and permission to adopt orphaned test processes on Linux.
- `make check-completions` requires Bash, Git's Bash completion (override
  `GIT_COMPLETION` for a nonstandard path), Zsh with standard functions,
  Fish 3.5 or newer, util-linux `script`, Python 3 and jq. Use
  `make check-completions CLI=./bin/git-inn` after a native build.
  The normal CLI integration suite also compares the vocabulary with
  help and the parser without requiring Zsh or Fish.
- `make check-cli-probe` exercises [help and completion](stage-9-cli.md).
  `make check-mcp` tests [two isolated MCP workers](stage-9-mcp.md).
  These optional experiments stay outside the installed CLI.
- `make sandbox` runs the [installed workflow](sandbox.md) in isolated Linux
  namespaces. It requires Bubblewrap and support for unprivileged user namespaces.
- `make check-version check-package` checks the build identity and rehearses
  [packaging](releases.md) without publishing a release.
- If you have the original .NET Repo Pool CLI, run
  `make compare REFERENCE_CLI=/path/to/repo-pool`. This optional
  [comparison](../tests/compare.sh) exercises discovery, fast-forward,
  ownership, blocked release, recovery and filtered history in two pools
  with separate clones. It checks common fields and outcomes. Database and
  JSON formats differ. Builds, installation and the other tests are independent
  of .NET and DataLinq.

The integration suites create temporary repositories and databases. They
cover [eight concurrent claims, crashes and write failures](../tests/integration.sh),
[Git synchronization](../tests/sync.sh) and [concurrent fetches](../tests/fetch.sh).
All remotes are local and the tests restrict Git to the file protocol. During
a paused fetch, a test reserves another clone and writes a file in the first
clone. The first update must stop before moving the base branch. Other suites
cover [upgrades](../tests/migrations.sh), [import](../tests/import.sh), [tables](../tests/views.sh),
[discovery](../tests/discovery.sh), [time zones and pagination](../tests/zones.sh)
and [terminal interaction](../tests/watch.py).

Run `make check-return-locks CLI=./bin/git-inn` after `make build` to
[measure returns](../tests/return-locks.sh) in two disposable clones with
`--sync none`. One Linux run measured 22 ms for an uncontended `leave`,
73 ms when the fixture cleared the lock at the first recheck and 511 ms
when it persisted.
With the CI JavaScript launcher (`CLI=./tests/git-inn` after emitting
`bin/source.js`), they took 174, 269 and 703 ms for `leave`. These samples include startup and the test
barrier. The 500 ms window limits polling, so it leaves time for a brief
lock to clear without adding a fixed delay to clean returns.

The [24 reservation laws](../proofs/LAWS.bend) describe pure functions. For example,
`lease_lifetime` says the ID, owner, token, task and start time survive until
the matching owner and token complete the release. Three core
[proofs](../proofs/SYNC_PROOF.bend) cover decisions based on a Git snapshot.
Local and tracking problems prevent a claim. A mismatched HEAD fails the
final check. The kernel also verifies the wrong-branch, base and upstream
cases, event selection, automatic search termination and the omission of the
optional token column from public lease and history projections. These
properties concern the model and query builders. Integration tests check
the actual JSON, including imported identifiers and arbitrary task text.

The phase round-trip proof uses the same encoder and decoder as storage.
Run `make mutation` to check that it detects a regression. The test changes
a blocked claim to a blocked release in a temporary copy and requires the
kernel check to fail at `phase_roundtrip`.

SQLite, locks, the operating system and Git are outside the proofs.
`bend src/main.bend --check-only` reports `SOME PROOFS FAIL` because the SQLite
binding calls external code. Use `make verify` for the model and the integration
suites for runtime behavior.

### Stage 7 session model

The [session commands](../src/application/sessions.bend) use the same
[decisions](../src/domain/session.bend) as the proofs. The key combines the
canonical pool root and stable session name. Repository and task are
separate inputs so changing either cannot open another slot.

1. Only `book` returning `Search` allows candidate selection. The
   [service](../src/application/service.bend) checks again in the initial lease
   transaction. A missing binding with an existing lease for that owner
   stops the search. For a saved binding, `Reuse` returns the claimed room.
   Conflicts, mismatches and interrupted operations retain the binding.
2. Under the checkout lock, [session storage](../src/storage/sessions.bend)
   checks the original reservation ID, owner and credential. It builds a
   snapshot from the private binding, registry and live lease. The commands
   use `plan` to decide whether to refresh, return, recover or refuse. The
   service repeats that decision in the write transaction and checks that
   the requested operation still agrees with it.
3. Before recording the final event, the service reloads the pending state.
   Storage checks `verified` and uses `after`, which calls `commit_binding`
   for a verified lease, to decide whether to retain or delete the binding.
   A failed event write or commit rolls back the lease and binding together.

The [session proofs](../proofs/SESSION_PROOF.bend) rule out another search
with any saved snapshot, prove reuse for identical verified claims, deny
foreign sessions and characterize binding retention for every completion.
`make mutation` also changes a temporary copy to discard a binding on failure
and requires BendTT to reject it at `binding_lifetime`.

These laws assume a unique slot per key, accurate snapshots and atomic
commits. The [command tests](../tests/sessions.sh) exercise simultaneous
bookings, late retries, process death during Git and lost responses.
The [integrity tests](../tests/session-integrity.sh) check stale bindings,
a failed final event and a deferred constraint failure at commit. The model
cannot establish these properties of the running system.

### Reproduce Linux CI

[Linux checks](../.github/workflows/ci.yml) runs read-only jobs for pull
requests into `main` and pushes to `main`. Use a fresh, disposable Ubuntu
24.04 x86-64 checkout with the packages listed in the [Linux setup
action](../.github/actions/linux/action.yml). Run the setup below, then
the command for the job you want to reproduce.

```sh
bash scripts/ci-tools.sh .tools proofs
export PATH="$PWD/.tools/bin:$PATH"
export BEND_LIBSQLITE="$PWD/.tools/libsqlite3.so.0"
bash scripts/ci.sh proofs
bash scripts/ci.sh identity
bash scripts/ci.sh archive
bash scripts/ci.sh native-build
bash scripts/ci.sh native
bash scripts/ci.sh experiments
bash scripts/ci.sh source 0 4
bash scripts/ci.sh source 1 4
bash scripts/ci.sh source 2 4
bash scripts/ci.sh source 3 4
```

[Setup](../scripts/ci-tools.sh) verifies SHA-256 digests for Bend 2.0.41,
SQLite 3.50.4 and Lean 4.34.0. It builds the SQLite CLI and shared library
together, checks JSON support and compiles the bundled BendTT kernel. Use
`kernel-only` for proofs alone or omit the last argument to skip Lean.
Setup and Bend's first package downloads need network access. The tests
use local remotes and disposable pools.

Run `native-build` before `native` and `experiments`. On GitHub both jobs
download the tested executable from that build and verify its revision.
The native job runs all integration suites and builds its JavaScript
reference in parallel with the first tests. Only the cross-runtime view
comparison waits for that reference. The experiments job builds the
CLI and MCP prototypes separately and runs their fixtures. It needs Git's
Bash completion script and util-linux `script`.
The source jobs emit JavaScript once per runner and start a fresh copy of
Bend's bundled Bun for every invocation. The identity job exercises the
ordinary source launcher in both a checkout and an archive. To compile
from source on every invocation, run `make integration INN_TEST_CLAIM_BATCH=2`.
The native job races eight claims at once. The source jobs run all eight
attempts in pairs. A local `make integration` defaults to eight contenders.

CI uses unoptimized Clang builds. Discard the checkout afterwards. Use a
clean default build for installation or release. The [manual release
workflow](../.github/workflows/release.yml) tests the optimized binary and a
fresh JavaScript build against every suite. It also runs the ordinary source
launcher for checkout and archive identity, pool initialization and doctor.
See the [CI measurements](ci.md) for timings, resource use and the failure
propagation test.
