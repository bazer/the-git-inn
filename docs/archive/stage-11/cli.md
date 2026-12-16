# Stage 11 CLI

> Archived for [Stage 11](https://github.com/bazer/the-git-inn/tree/b3f8c557a62b2176fd133612ade032be1e9a1dac). See the [current guides](../../README.md) for usage.

The [Stage 11 plan](plan.md) explains the command structure. The
[user guide](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md) covers the source CLI. For a published 0.7.0
binary, use the [0.7.0 guide](https://github.com/bazer/the-git-inn/blob/v0.7.0/docs/guide.md).

## Short help

`git inn`, `git inn -h` and `git inn help` show the same screen.
It fits an 80×24 terminal without scrolling.

```text
The Git Inn — A Bend & Breakfast for Git clones.
Usage  git inn [--pool PATH] COMMAND [OPTIONS]

Your booking
  book "Task"     Book a clean room
  room            Show your current room
  resume          Resume work and refresh your booking
  leave           Return your room
  retry           Complete an interrupted booking or return

Overview
  status          Show room availability and current bookings
  history         Show recent activity
  doctor          Check pool health

Administration
  pool            View and configure the pool
  maintenance     Inspect rooms and merged branches
  instructions    Generate instructions for coding agents

  help COMMAND    Learn about a command
  help commands   Show all commands and options
  --version       Show the installed version
```

Git can intercept `git inn --help`. Use `git inn -h` or `git-inn --help`.
Help works outside a pool. `git inn help pool create` and
`git inn pool create -h` open the same page.

## Full command tree

`git inn help commands` lists the following forms and their options.
Brackets mark optional arguments. `ROOM` is a room name such as `repo-0`.

```text
git inn [--pool PATH]
  book "TASK"
  room
  resume
  leave
  retry

  status [ROOM]
  history [ROOM]
  doctor

  pool
    create SOURCE [N]
    expand to N
    register PATH
    set-sync POLICY
    import FILE --root DIR --repo NAME [--legacy-stopped]

  maintenance
    remove
    remove ROOM BRANCH
    remove ROOM REF TIP [ROOM REF TIP ...] (--dry-run | --apply)

  instructions
  help [COMMAND]
  help commands
  --version [--details]
```

`room` always looks up one session. `status` reports live availability.
`pool` alone shows the [registered paths and settings](plan.md#three-questions)
even if a clone is missing. Booking a room never changes that inventory.

## Everyday use

Run `git inn book -h` for examples and the options that apply when booking.

```text
git inn book TASK

Book a clean room
Repeat the same task after a lost reply to get the same room.
Choose --repo NAME when the pool has several repositories.
Use a distinct --session NAME for each worker outside a Codex thread.

  git inn book "Fix login"
  git inn book "Fix login" --repo api

  --pool PATH           Select the pool instead of using REPO_POOL or discovery
  --repo NAME           Select a repository
  --session NAME        Override CODEX_THREAD_ID and GIT_INN_SESSION
  --json                Print a structured result
```

After booking, use the saved repository. `room` verifies the booking
without refreshing it. `resume` refreshes it. Show the absolute path on
its own line when safe, so a person can use an ordinary `cd`. The table
below shows a selection of the columns available on wider terminals.

```text
$ git inn room
repo-0  api  fix/login
/work/team/repo-0

$ git inn status
  Room        Repo      State        Task / note
  repo-0      api       claimed      Fix login
  repo-1      api       free         -
  repo-2      web       blocked      dirty_checkout

$ git inn status repo-2
repo-2  web  blocked  docs/menu
/work/team/repo-2
Task  Update menu
Reason  dirty checkout
 M menu.html
The room is still booked. Resolve the cause and confirm Git has stopped before the owner runs git inn retry.
```

A missing booking never falls back to another room. For scripts,
`room --path` writes one verified path or fails with empty stdout.
Use `room --json` for paths that cannot safely fit on a line.

## Create and grow a pool

```sh
git inn --pool ./team pool create https://github.com/bazer/the-git-inn.git 4
git inn --pool ./team pool expand to 6
```

Omit the count to create one room. With no explicit destination or
`REPO_POOL`, creation uses a directory named after the source. It prints
the actual path and a booking example with `--pool PATH`.

Counts are totals from 1 to 1000 per repository. In this example expansion
adds two rooms. Repeating either request must never create duplicates or
shrink the pool.

Use `pool register PATH` to bring an existing clone into the pool.
Use `pool set-sync on-book`, `pool set-sync both` or `pool set-sync none`
to fetch on booking, on booking and return, or never. New repositories
default to `on-book`. Existing settings survive the change in terminology.

## Remove merged branches

`git inn maintenance` remains a read-only report. In a terminal,
`git inn maintenance remove` opens a fresh list of eligible local branches.
Select one or more numbers separated by spaces. Show the full commit ID
for each selection before asking for approval.

```text
$ git inn maintenance remove
    Room    Merged branch  Commit
1   repo-0  fix/login      9f43e12
2   repo-2  docs/menu      3c7895a

Select branches by number (Enter to cancel) > 1

repo-0  fix/login  9f43e12a6c58eabce904b8b66391a8a33f7b50c6
Remove this local branch and its reflog? [y/N] y
Removed fix/login from repo-0.
```

If you know the name, `git inn maintenance remove repo-0 fix/login`
goes straight to the same review. Match the exact local branch in that
room. A number only selects a row in the current prompt. Never accept
a row number from an earlier report.

- Prompt only with terminal input and output. Hold no locks while waiting.
  Cancel without changes if the list is empty, the selection is invalid
  or the user presses Enter, declines, closes input or interrupts before
  approval.
- Bind each choice to its room, full local ref and original full commit ID.
  Recheck under the room lock immediately before removal. Skip the branch
  if the room is now booked, the branch tip, base or tracking ref changed,
  or an eligibility check fails. Never silently substitute a new commit.
- Preserve the [guarded deletion checks](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#remove-reviewed-local-branches).
  Only remove the selected local branches and their reflogs. Never fetch
  or delete remote branches. Report removals, skips and failures separately.
  Earlier removals survive a later failure.

For automation, `maintenance --json` supplies exact selections. Scripts
pass the same reviewed values to both commands.

```sh
git inn maintenance remove repo-0 refs/heads/fix/login "$tip" --dry-run
git inn maintenance remove repo-0 refs/heads/fix/login "$tip" --apply
```

`TIP` is the full lowercase object ID from the report. Repeat the three
arguments for additional branches. Require this form for pipes and JSON.
Reject `--apply` without exact selections, including a short branch name.
Never infer approval from a pipe.

## Import a Python pool

Keep `pool import` available for users of the Python Repo Pool tool.
Accept its version 1 `repo-pool.json` directly. The file contains a
`leases` object and may include a `history` array and extra metadata.
See the [import guide](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#importing-legacy-json) for supported fields
and the separate .NET storage format.

```sh
git inn --pool ./team pool import ./old/repo-pool.json --root ./old --repo api
```

`--pool` selects the destination. `--root` is the directory containing the
old clones. `--repo` names their group in the destination. Preview is the
default, even if the destination does not exist. Show discovered rooms,
missing clones, history counts, outstanding reservations and any conflicts.
A preview must never create or upgrade a database, register rooms or
write clone markers.

1. Preview while the Python client is still in use. Find rooms in the
   leases, history and direct `vMaster-*` child directories. Reject
   symlinks and paths outside the clone root. Mark missing clones unavailable.
2. Finish all bookings and resolve blocked or interrupted operations with
   the Python tool. Stop all old writers, back up the final JSON file and
   preview it again. Never run two managers on the same clones.
3. Repeat with `--legacy-stopped`. Git Inn validates the final file again
   and refuses to write if any reservations remain. An imported booking
   would have no verified session to return it.
4. Git Inn initializes the destination and registers the repository as
   needed. A first import requires a group with no bookings or history.
   Check `doctor`, `status` and `history` before booking with Git Inn.

```sh
git inn --pool ./team pool import ./old/repo-pool.json \
  --root ./old --repo api --legacy-stopped
```

Leave the original JSON and Git branches untouched. Preserve event times,
owners, tasks and private metadata. Map legacy identifiers to fresh public
IDs. Keep the existing SHA-256 check so repeating the same file after an
interruption can finish writing markers without duplicating history.

## Options by task

Offer these options in the relevant command's help. Keep specialized
options off the first screen.

| Where | Options and defaults |
| --- | --- |
| Select a pool | `--pool PATH` overrides `REPO_POOL` and local discovery. |
| Personal commands | Use `--session NAME`, then `CODEX_THREAD_ID`, then `GIT_INN_SESSION` in order of precedence. Keep a distinct identity per worker. |
| `book` | `--repo NAME` chooses among multiple repositories. Subsequent commands use the booking. |
| `room` | `--path` and `--json` are mutually exclusive. |
| `status`, `history` | `--repo NAME`, `--details`, `--table`, `--json`, `--watch` with optional `--interval SECONDS` (default 3). Choose one of table, JSON or watch mode. |
| Table and watch output | `--width COLUMNS`, `--color auto\|always\|never`. |
| `status` | `--fast` skips Git checks. `--stale-minutes N` defaults to 60. A stale booking remains occupied. A single room shows details by default. |
| `history` | `--owner ID`, `--limit N`, `--before SEQUENCE`, `--include-heartbeats`. Show 30 recent final events. Zero means all matches and is the watch default. |
| `doctor` | `--sandbox` allows `--session NAME` and `--probe-remote`. Only the probe contacts a remote. |
| `pool create` | `--name NAME` and `--time-zone IANA_ID` for a new pool. Default to UTC. Infer the repository name from the source or supply `--repo NAME`. |
| `pool create`, `pool register`, `pool import` | For a new repository, `--base-branch` defaults to `main`, `--remote` to `origin` and `--sync` to `on-book`. |
| `pool register` | `--repo NAME` selects or establishes a repository. `--name NAME` overrides the room's directory name. |
| `pool expand`, `pool set-sync` | Choose `--repo NAME` when several exist. Expansion accepts `--source SOURCE`. Preview a policy change with `--dry-run`. |
| `pool import` | Require `--root DIR` and `--repo NAME`. Only `--legacy-stopped` authorizes writing. |
| `maintenance`, `instructions` | `--repo NAME` limits the report or generated instructions to one repository. |
| `maintenance remove` | Use `--dry-run` or `--apply` only with exact selections. |

Default to readable text in a terminal and JSON for redirected booking
commands and reports. `--json` requests structured output explicitly.
Keep `instructions` in Markdown, `room --path` as plain text and scripted
branch removal in JSON. Send errors to stderr and keep private credentials
out of all output.
