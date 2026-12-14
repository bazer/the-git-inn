# The Git Inn — Stage 11 plan

Make it possible to book a room, find it in a fresh shell and return it
using only built-in help. In a pool with one repository and a stable
session, the everyday workflow needs no flags.

```sh
git inn status
git inn book "Fix login"
git inn room
git inn resume
git inn leave
```

`room` looks up the current booking without changing it. `resume` also
refreshes the heartbeat. Save work on a task branch before `leave`.
Use `retry` only for an interrupted or blocked booking or return, after
fixing the cause and confirming the previous command and Git have stopped.

Stage 11 proposes changes to [0.7.0](docs/releases/v0.7.0.md). See the
[user guide](docs/guide.md) for commands available today.

## One name for each concept

A **pool** contains repositories. A **repo** holds shared settings such as
the base branch, remote and sync policy. A **room** is one registered,
independent clone of a repo. A **booking** assigns a room to a session.

For example, the `api` repo might have two rooms, `repo-0` and `repo-1`.
A third room, `repo-2`, might belong to `web`. Changing the sync policy for
`api` affects both of its rooms. Booking `repo-0` leaves `repo-1` available
to another worker if it is ready.

Call each registered clone a *room* in help and terminal output. The current
`checkout` commands register and list clones. They never switch branches.
Keep `repo` for configuration shared by several rooms.

| Question | Proposed command | What it does |
| --- | --- | --- |
| Where am I booked? | `room` | Verify the session's room and show its branch and path. |
| Which rooms can I use? | `status` | Inspect readiness and reservations across the pool. |
| Why is one room blocked? | `status repo-0` | Show that room's details and next step. |
| Which clones are registered? | `room list` | List names, repos and paths without inspecting Git. |
| How do I register an existing clone? | `room add PATH` | Register it with the sole repo, or require `--repo NAME` to choose one. |
| Which repos are configured? | `repo` | List repos and their settings, like `repo list`. |

For new clones, teach `setup` and `expand`. People who use them can skip
manual registration. Keep `checkout list` and `checkout add REPO PATH`
working with their original arguments and output. Reuse the
[registration checks](src/storage/registry.bend) and optional `--name`
for `room add`. Keep stored room names and JSON keys such as
`checkout` unchanged. Never interpret `room list` or `room add` as a
session lookup or accept `--path` with them.

## One booking workflow

Use the existing [session commands](docs/guide.md#session-commands) for all
booking examples in the quick start and short help.

| Session command | Existing script command | Responsibility |
| --- | --- | --- |
| `book "Task"` | `claim auto --task "Task"` | Choose and reserve a ready room. |
| `resume` | `heartbeat` | Refresh the reservation. A session also reports the branch and path. |
| `leave` | `release` | Return the room after Git checks. |
| `retry` | `recover` | Finish the saved operation. A session knows which action was pending. |

These pairs share [reservation logic](src/application/service.bend).
They differ in who keeps the credentials. A session has one private
[binding](src/storage/sessions.bend) per pool. Scripts can manage several
rooms with the same owner and different tokens. A reservation from a
[legacy import](docs/guide.md#importing-legacy-json) can lack a session
binding entirely. `claim` can select an exact room or try a preferred
room first and fall back to another.

Keep all four script commands working in Stage 11. Move their examples to
the script reference. Keep tokens and owner overrides out of session
commands. Never infer ownership from a name, directory or stale heartbeat.
Before retiring any command, demonstrate a migration for existing and
imported reservations, including interrupted operations. Assess exact room
selection separately if a real session workflow needs it. A request for
one exact room must never silently fall back to another.

## Work items

### 11A — Fix surprising behavior first

Add regressions for the following 0.7.0 cases.

- `book Test --session -h` currently books a room for the session `-h`.
  Reject the missing value before any action. Preserve explicit token
  values and cover recovery of existing bookings with that name via
  `CODEX_THREAD_ID=-h git inn resume`.
- `book Test --version` reports success without booking. Reject version
  requests mixed with commands. Retain `--version --details`.
- Outside a pool, `boook`, `book` without a task and invalid option
  combinations can report a missing pool. Check syntax before discovery
  or schema changes. Suggest only known spellings, never echo arbitrary
  arguments or automatically run a correction.
- After `setup` or `expand`, make the suggested command work from the
  caller's directory. Quote the canonical `--pool` path and select the repo
  explicitly, following the [agent instructions](src/application/instructions.bend).
  Test with spaces, quotes and `REPO_POOL` pointing to a different pool
  containing a repo of the same name.
- After a blocked return, `resume` can repeat the advice to retry. Report
  the cause, whether the booking remains active and one safe next step.

### 11B — Make help the starting point

In 0.7.0 all 24 command forms return the same 31 lines for `-h`.
Keep `git inn`, `git inn -h` and `git inn help` within one 80×24 terminal.
Lead with the five session commands, `status`, `history`, `setup` and
`doctor`. Give each a one-line purpose. Keep commands short and group them
in `git inn help commands` by task.

| Group | Commands |
| --- | --- |
| Your work | `book`, `room`, `resume`, `leave`, `retry` |
| Inspect the pool | `status`, `history`, `doctor` |
| Set up and maintain | `setup`, `expand`, `instructions`, `maintenance`, `maintenance remove` |
| Configure repos and rooms | `repo`, `repo add`, `repo set-sync`, `room list`, `room add`, `init`, `import` |
| Script compatibility | `checkout list`, `checkout add`, `claim`, `heartbeat`, `release`, `recover` |

`git inn book -h` and `git inn help book` should explain the task, defaults,
examples and relevant options. Cover nested commands such as `repo set-sync`.
Help must work without a pool or session. Git may intercept `git inn --help`.
Document `git inn -h` and `git-inn --help`.

Describe accepted command forms, options, constraints and examples together
in Bend. Use that definition for help, validation and static completions.
Keep the [strict parser](src/cli/args.bend) and the compatibility cases
from [Stage 9](docs/stage-9-cli.md). Reject duplicate options, allow
interleaved flags and preserve inline tokens.

### 11C — Give people readable answers and preserve script output

Use concise text or tables in a terminal for `room`, `doctor`, `setup`,
`expand` and registry listings. Show the absolute room path on its own
line when safe. Send short, actionable errors to stderr even for parsing
and discovery failures. Keep structured errors on stderr in JSON mode
and health reports on stdout. Preserve redaction and exit codes.

Keep JSON for redirected session commands and views and for explicit
`--json` where supported. Preserve Markdown instructions, text maintenance
previews, sandbox diagnostics, token command JSON and the single verified
path from `room --path`. Keep explicit confirmation for branch removal and
legacy import. Showing tokens still requires `status --json --show-tokens`.

### 11D — Make choices visible only when needed

Implement the room and repo vocabulary above. Show the repo in `status`
when multiple repos exist. When a new booking needs `--repo`, list valid
choices. Reuse the saved repo on later session commands. Keep `--repo`
available as an explicit check. Distinguish an empty pool from a choice
between several repos.

Explain that `expand --rooms 3` adds one room when the repo has two.
Test whether `expand to 3` is clearer before adding another spelling.
Explain that `history --limit 0` includes all matching events and
`status --fast` skips Git checks. An unreserved room can still be unready.

Teach `both`, `on-claim` and `none` by when they fetch. Accept `ff-only`
as an alias for `both`. Preserve existing policies and the different
defaults for `setup` (`on-claim`) and `repo add` (`ff-only`). Evaluate a
common default for new repos separately.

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

### 11F — Check completion, documentation and migration

The 0.7.0 completion helper offers 54 candidates after `git inn`. Show
common commands first and match other commands as the user types. Suggest
options after a dash. Keep Bash, Zsh and Fish completion offline and
independent of private pool data. Check conflicts and required values
against the same definitions used by help.

Update the README, guide, generated instructions and agent example with
the new workflow and a mapping for existing callers. Move the low-level
token walkthrough out of the README. Repeat the [two-worker pilot](docs/pilot.md)
using built-in help from a fresh shell, including a lost reply, blocked
return and successful retry.

## Verification for each change

Use disposable pools, local remotes and temporary installation prefixes.
Keep application logic in Bend and proofs independent of Git and SQLite.
Test changed behavior on both launchers. Review each change, fix findings
and repeat the relevant checks. Record the revision and results in its PR.

- Check help and invalid requests outside a pool and against an old schema.
  Verify that neither can book a room or migrate the database.
- Compare terminal, pipe and explicit JSON results with 0.7.0. Exercise
  both old and new spellings, token recovery and imported leases.
- Test paths with spaces, quotes, Unicode and controls. A failed
  `room --path` must leave stdout empty and the shell in its original
  directory. Verify that lookup never refreshes a booking or fetches.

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
