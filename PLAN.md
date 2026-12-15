# The Git Inn — Stage 11 plan

Give each command one scope. A developer should be able to book, find
and return a room without learning how the pool is configured. This is a
breaking redesign of [0.7.0](docs/releases/v0.7.0.md). The [user guide](docs/guide.md)
describes the commands available today.

## Three questions

| Question | Command | Answer |
| --- | --- | --- |
| Where am I working? | `git inn room` | My verified booking, branch and directory. |
| What is available now? | `git inn status` | Current reservations and Git readiness across the pool. |
| How is this pool set up? | `git inn pool` | Configured repositories, their shared settings and registered room paths. |

A room is an independent Git clone. A repository can have several rooms.
For example, a pool with two clones of `api` and one of `web` might show
the following configuration.

```text
$ git inn pool
api  ·  main  ·  origin  ·  fetch on booking
  repo-0  /work/team/repo-0
  repo-1  /work/team/repo-1
web  ·  main  ·  origin  ·  fetch on booking
  repo-2  /work/team/repo-2
```

Booking `repo-0` changes `room` for that session and `status` for everyone.
The output of `pool` stays the same. Changing the sync policy for `api`
affects both of its rooms and leaves `web` alone. The repository name
selects a group of rooms. It needs no command of its own.

## My booking

In a pool with one repository and a stable session, use plain commands.

```sh
git inn book "Fix login"
git inn room
git inn resume
git inn leave
```

- `book` reserves one ready room. Repeating the task after a lost reply
  returns the same booking. With multiple repositories, select one when
  booking, for example `git inn book "Fix login" --repo api`.
- `room` only looks up the current session's booking. Keep `room --path`
  and `room --json` for scripts. A missing, stale or blocked booking
  returns an error. Never fall back to a list or another session's room.
- `resume` refreshes the heartbeat and shows the branch and path.
- `leave` returns the room. Save work on a task branch first.
- `retry` finishes the saved booking or return. Fix the cause and confirm
  the previous command and Git have stopped before retrying.

After booking, use the saved repository. These commands never change
pool configuration. Scripts use the same commands with a distinct session
for each concurrent task.

## Shared configuration

Put all registration and policy changes under `git inn pool`. The scope
is the selected pool, even when the caller has no booking. The existing
`--pool PATH` option selects that pool explicitly.

| Proposed command | Effect |
| --- | --- |
| `pool` | Display the configuration grouped by repository without inspecting Git. |
| `pool setup SOURCE --rooms N` | Create independent clones for a repository, initializing the pool if needed. |
| `pool expand to N` | Grow the selected repository to N rooms in total. A smaller target removes nothing. |
| `pool register PATH` | Register an existing independent clone as a room. |
| `pool set-sync POLICY` | Set when the selected repository fetches. Preview with `--dry-run`. |
| `pool import FILE` | Import an inactive legacy registry. Require a preview or confirmation that legacy writers have stopped. |

`pool` replaces both inventory lists. It must include repositories with
no rooms and registered paths that are currently unavailable. There is no
`pool list`, `room list` or `room add`. A missing session must never prevent
an operator from inspecting configuration. A session must never select
a repository on behalf of an administrative command.

Fold initialization into setup, first registration and import. For manual
registration or import into a new pool, require an explicit destination
with `--pool PATH`. Keep pool naming and time zone options on creation.
A plain `git inn pool` never creates a pool.

For existing clones, `pool register /work/clone-a --repo api` establishes
`api`. With one repository, `pool register /work/clone-b` can use it
directly. Require an explicit name to introduce another group. Validate
the clone, remote identity, base and [pool binding](src/storage/registry.bend)
before committing registration. Never change existing settings implicitly.

For operations on an existing group, infer it only when the pool has
exactly one. With two groups, `git inn pool expand to 4 --repo api` grows
`api` alone. Omitting `--repo` must explain the choices and change nothing,
even when the caller has a booking in `api`.

## Remove the old interfaces

Delete the following command paths from dispatch, help, completions,
examples and release builds. Ship no aliases or deprecation period.

| Remove | Use instead |
| --- | --- |
| `claim`, `heartbeat`, `release`, `recover` | `book`, `resume`, `leave`, `retry` respectively |
| `repo list`, `checkout list` | One combined `pool` view |
| `repo add`, `checkout add` | `pool setup` for new clones or `pool register` for existing ones |
| `repo set-sync` | `pool set-sync` |
| `init` | Initialize during setup, registration or import. |
| Top-level `setup`, `expand`, `import` | The corresponding operations under `pool` |

Remove the `repo` and `checkout` command groups entirely. Remove manual
token input and disclosure, including `--token`, `--show-tokens` and
`REPO_POOL_OWNER`. Drop `--action`, `--task` and `--prefer`. Keep `--owner`
only as a history filter. Do not copy manual room selection or credential
management into `book`.

The [reservation model](src/domain/pool.bend) still needs ownership checks,
heartbeats and recovery. Keep credentials private to the [session binding](src/storage/sessions.bend).
Preserve pending operations for `retry`. An old reservation without a
verified binding remains occupied. Report it for inspection and never
adopt or free it automatically. Reject [legacy imports](docs/guide.md#importing-legacy-json)
containing active reservations before writing anything.

## Work items

### 11A — Fix surprising behavior first

- Reject `book Test --session -h` before booking. A help switch cannot
  supply a missing option value.
- Reject `book Test --version`. Keep `--version --details` for build identity.
- Check command syntax before pool discovery and schema changes. Outside a
  pool, `boook` should suggest `book` and `book` should show the missing task.
  Use known spellings and fixed examples. Never echo arbitrary arguments or
  run a suggested correction.
- After setup or expansion, quote the canonical `--pool` path and select
  the intended repository in the suggested booking command. Test a caller
  outside the pool with `REPO_POOL` pointing to another pool that also
  contains a repository named `api`.
- After a blocked return, report the cause, whether the room is still
  booked and one safe next step. Avoid duplicate retry instructions.

### 11B — Define commands and help together

In 0.7.0 all 24 command forms return the same 31 lines for `-h`.
Keep `git inn`, `git inn -h` and `git inn help` within one 80×24 terminal.
Lead with the booking workflow and give a one-line purpose for each group.
Use `git inn help commands` for the full index.

| Scope | Commands |
| --- | --- |
| My booking | `book`, `room`, `resume`, `leave`, `retry` |
| Inspect the pool | `status`, `history`, `doctor`, `instructions` |
| Configure the pool | `pool` and its subcommands |
| Review and remove merged branches | `maintenance`, `maintenance remove` |

`git inn book -h` and `git inn help book` should explain the task, defaults,
examples and relevant options. Cover nested commands such as `pool set-sync`.
Help must work without a pool or session. Git may intercept `git inn --help`.
Document `git inn -h` and `git-inn --help`.

Describe commands, scopes, options, constraints and examples together in
Bend. Use that definition for help, validation and static completions.
Keep the [strict parser](src/cli/args.bend). Reject duplicate options and
allow interleaved flags as tested in [Stage 9](docs/stage-9-cli.md).

### 11C — Give people readable answers

Use concise text or tables in a terminal. Show the absolute room path on
its own line when safe. Use JSON for redirected booking commands and views
or explicit `--json`. Keep the single verified path from `room --path` and
Markdown from `instructions`. Keep explicit confirmation for branch removal
and legacy import.

Send actionable errors to stderr, including parsing and discovery failures.
Keep structured errors on stderr in JSON mode and health reports on stdout.
Keep credentials out of terminal text, JSON, history and diagnostics.

### 11D — Separate booking, inspection and configuration

Implement the command map above and remove the old interfaces. Show the
repository in `status` when several exist. Allow
`status repo-0` to explain a single room's readiness. Show valid choices
when `--repo` is needed. Distinguish an empty pool from an ambiguous choice.

Explain that `pool expand to 3` adds one room when the repo has two.
Explain that `history --limit 0` includes all matching events and
`status --fast` skips Git checks. An unreserved room can still be unready.

Use `on-book`, `both` and `none` for fetching on booking, on booking and
return, or never. Use one default for new repositories, `on-book`.
Translate stored policy names at the CLI boundary without changing when
an existing pool fetches. Require all rooms in the target repository to
be returned before a policy change.

### 11E — Make fresh shells easier

Evaluate `GIT_INN_SESSION` for people without `CODEX_THREAD_ID`. Test
`--session` first, then the existing thread identity, then the opt-in
fallback. Require a stable, distinct name per worker. Never pick the last
active room or silently share an account-wide session.

Show the path in the terminal so a user can type an ordinary command
such as `cd '/work/team pool/repo-0'`. Keep the shell expression below
in the [guide for scripts](docs/guide.md#finding-the-active-checkout).

```sh
dir=$(git inn room --path) && cd -- "$dir"
```

The shell captures the verified path in `dir` with `$(...)`. The `&&`
runs `cd` only after a successful lookup. Quotes preserve spaces and
`--` ends option parsing.

A standalone executable cannot change its parent shell's directory.
Try an optional `inn-cd` shell function that performs both steps without
replacing `git` or editing shell profiles. Keep agents able to work with
the absolute path directly.

### 11F — Check completion and real workflows

The 0.7.0 completion helper offers 54 candidates after `git inn`. Show
common commands first and match other commands as the user types. Suggest
options after a dash. Keep Bash, Zsh and Fish completion offline. Only
`pool` offers configuration verbs. Never suggest private values.

Replace the token walkthrough with a session example. Update the README,
guide, generated instructions, agent example, installation checks and
pilot. Repeat the [two-worker pilot](docs/pilot.md) using built-in help
from a fresh shell, including a lost reply, blocked return and successful
retry.

## Verification for each change

Use disposable pools, local remotes and temporary installation prefixes.
Keep application logic in Bend and proofs independent of Git and SQLite.
Test changed behavior on both launchers. Review each change, fix findings
and repeat the relevant checks. Record the revision and results in its PR.

- Verify help, invalid requests and removed commands outside a pool and
  against an old schema. They must never book, migrate or change the pool.
- In a two-repository pool, compare `pool` output before and after a booking.
  Check `room` from both sessions and `status` from a third shell without a
  session. Reject `room list` and `room add` with no side effects. Check
  that a booking cannot resolve an ambiguous configuration change.
- Test concurrent bookings, missing bindings, interrupted returns and
  imports with active reservations. Port process tests to sessions while
  retaining model coverage of ownership, heartbeat and recovery.
- Test terminal, pipe and JSON results. Cover paths with spaces, quotes,
  Unicode and controls. A failed `room --path` must leave stdout empty and
  the shell in its original directory. Lookup never refreshes or fetches.

Keep [Linux CI](docs/ci.md) coverage and the target of at most one minute
per regular job, preferably under 30 seconds. Before release, run the full
suite including the [isolated sandbox trial](docs/sandbox.md).

```sh
make test verify demo mutation property-mutation
make integration-native
make integration
make check-completions CLI=./bin/git-inn
make check-cli-probe check-mcp
make check-version check-package
make sandbox
```

## Previous work

[Stage 10 plan](docs/stage-10-plan.md) · [Stage 9 plan](docs/stage-9-plan.md) ·
[Stage 8 plan](docs/stage-8-plan.md) · [Stage 7 plan](docs/stage-7-plan.md) ·
[Stage 6 plan](docs/stage-6-plan.md)
