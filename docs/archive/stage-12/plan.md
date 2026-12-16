# The Git Inn — Stage 12 plan

> Archived after [0.8.0](../../releases/v0.8.0.md). See the [current plan](../../../PLAN.md) and [guides](../../README.md).

Within a minute, a new reader should understand how independent Git clones
let people and agents work in parallel and how to book and return a room.
The first example should work in a regular terminal and in Codex.

[Stage 11](../stage-11/plan.md) landed in [PR #78](https://github.com/bazer/the-git-inn/pull/78).
Keep its [command structure](../stage-11/cli.md). Stage 12 applies the
same distinction between personal bookings, live availability and pool
configuration to the documentation. Finish by publishing **The Git Inn
0.8.0** with release notes covering both stages.

## Starting point

At `b3f8c55` the [README](https://github.com/bazer/the-git-inn/blob/b3f8c557a62b2176fd133612ade032be1e9a1dac/README.md) ran to 201 lines and the
[user guide](https://github.com/bazer/the-git-inn/blob/b3f8c557a62b2176fd133612ade032be1e9a1dac/docs/guide.md) to 1,047. Across 25 Markdown files, the audit
found no broken local links in 332 references. All 63 shell blocks passed
syntax checks. Running the first booking in a fresh pool still failed
with exit code 2 in a shell without a session identity.

The published [0.7.0](../../releases/v0.7.0.md) and the Stage 11 build
both report `0.7.0`. Only the latter understands `pool create`. Readers
need a continuous path from choosing a build to returning their first room.

## Work items

### 12A — Match installation and examples to the build

- Separate the published binary and its [tagged guide](https://github.com/bazer/the-git-inn/blob/v0.7.0/docs/guide.md)
  from the source build and its examples. Set [VERSION](../../../VERSION) to
  `0.8.0` for the candidate. Identify development builds by commit with
  `git inn --version --details` and check available commands with `git inn -h`.
  Keep the 0.7.0 install path available while 0.8.0 is in development.
- Update the [mise instructions](../../installation.md#install-with-mise) that
  previously selected 0.6.0 and described 0.7.0 as upcoming. Keep explicit old
  versions for upgrade and rollback tests. Use `pool create` in the
  Stage 11 release rehearsal. Label pre-upgrade steps such as `checkout list`
  with the client that supports them and use `pool` for current inventory.
- Use `doctor --json` for root, database path and time zone. Explain that
  `--sync none` skips fetching but `room` can still verify a bound remote.
  Distinguish clients by supported schema when describing upgrades.
- When reviewing the entire history after import or before backup, use
  `history --details --include-heartbeats --limit 0`. The usual 30-event
  view can hide older entries. Keep the full backup and restore procedure.

### 12B — Shorten the README around the first booking

Aim for 60–80 lines. Keep the name, *A Bend & Breakfast for Git clones*,
the license and a brief experimental Linux notice. Explain that the pool
runs locally without a server and needs independent clones on a local
filesystem. Only one guest can book the last available room.

> Each room is an independent Git clone. Book a room, work on a branch
> and return it when you're done. Your branches and commits stay in the clone.

1. Link to the installation steps for the example's build. Let readers
   with an existing pool skip creation. Otherwise show
   `git inn --pool ./team-pool pool create SOURCE 3` with a concrete
   repository URL, then enter the pool directory.
2. Before `git inn book "Fix the login page"`, explain automatic Codex
   identity. In a regular shell show `export GIT_INN_SESSION=alice-1`
   with a distinct, stable name per worker. No profile edits are needed.
3. Put the terminal result beside the booking. Open the printed path,
   create a task branch with `git switch -c fix-login`, commit the work,
   run `git inn leave` and confirm `free`. Never assume a room number.
4. Close with the three questions below and links to the guides.
   Mention `resume` for a fresh shell, `instructions` for agents and
   `help commands` for the index.

| Question | Command |
| --- | --- |
| Where am I working? | `git inn room` |
| What's available? | `git inn status` |
| What's configured? | `git inn pool` |

Use automatic discovery inside the pool. Leave `REPO_POOL`, multi-repository
selection, policy changes, shell substitution and JSON to the relevant guides.

### 12C — Organize the guides by task

Make `docs/README.md` a short index of reader questions. Split the current
guide and the user-facing parts of [releases](../../releases.md) into the
following pages under `docs/`. Give each procedure one home and link to it.
Keep `docs/guide.md` as a short pointer for existing links and project
instructions that still refer to it.

| Page | What the reader can do |
| --- | --- |
| `installation.md` | Install a release or build from source, verify it, enable completions, back up, upgrade and restore. |
| `getting-started.md` | Create or find a pool, book a room, work on a branch, resume and return it. |
| `agents.md` | Set up a project for Codex or several independent workers. |
| `pools.md` | Register existing clones, expand a repository, choose a sync policy and inspect status and history. |
| `maintenance.md` | Review merged local branches, select by number or name, confirm or cancel removal. |
| `troubleshooting.md` | Diagnose failures, preserve work and retry an interrupted booking or return. |
| `automation.md` | Use shell helpers, environment variables, JSON, exit codes and scripted maintenance. Include the [local demo](../../automation.md#try-a-local-demo). |
| `migration.md` | Import a v1 JSON file from Python Repo Pool and verify the result. |

Walk through [Python import](../../migration.md) from a
read-only preview. Finish bookings, stop legacy writers, back up the final
file and preview it again before `pool import FILE --legacy-stopped`.
Check health, rooms and complete history. Cover recovery with identical
input after an interruption and verify that no events are duplicated.
Never run both managers on the same clones.

### 12D — Keep agent instructions short and consistent

Align [the example](../../../AGENTS.example.md), [generated instructions](../../../src/application/instructions.bend)
and the agent guide. Say *book a room*, *your booking*, *resume* and
*return a room*. Keep exact technical names in JSON, errors and model
descriptions. For people, show `room` and the directory it prints.

Cover distinct sessions across shells, explicit pool selection and choosing
a repository at booking. A stale booking remains occupied. Before `retry`,
confirm the previous command and Git have stopped, fix the cause and use
the same session. Put current [sandbox](../../integrations/sandbox.md) and [T3](../../integrations/t3.md)
instructions in `docs/integrations/`. Verify the booked clone before
working in a multi-clone workspace.

### 12E — Separate development, releases and project history

- Put build, test and CI instructions in `CONTRIBUTING.md`. Describe the
  reservation model, BendTT proofs and their limits, SQLite transactions
  and Git locks in `docs/architecture.md`.
- Keep publication and asset verification in `docs/releases.md`, versioned
  notes in `docs/releases/` and current priorities in `PLAN.md`.
- Archive completed plans, experiments and measurements by stage under
  `docs/archive/`. Extract current guidance from mixed reports first.
  Preserve commands in their historical context and identify the tested
  revision. Update incoming links and heading references with each move.

### 12F — Check the documentation in CI

Use the [command catalog](../../../src/cli/catalog.bend) and built-in help as the
reference for commands and options. Avoid a second hand-maintained index.

- Check relative links and heading anchors across all Markdown files.
- Validate current command examples against the CLI, including nested
  commands. Scope these checks to the documented version so historical
  examples and deliberately invalid commands keep their meaning.
- Run the actual quick start with a local remote in a temporary pool.
  Start once without inherited pool or session variables and once with a
  unique Codex thread. Use a terminal for the human-readable example and
  verify the printed path, branch and final room state.
- Exercise the matching installation instructions and first booking with
  the packaged binary in the [release checks](../../../.github/workflows/release.yml).
  Verify the selected commit. Keep routine example tests offline.

### 12G — Rehearse a first visit

Start from the README in a clean environment. Follow only the linked
instructions for each build. Record where a first-time user has to guess,
fix the text and repeat the walkthrough.

Repeat the [two-worker pilot](../../pilot.md) with the Stage 11 commands.
Record the tested build and verify the following outcomes.

1. Each worker gets a different room. `room` follows each session,
   `status` reflects both bookings and `pool` stays the same.
2. A worker can resume in a fresh shell, encounter a blocked return,
   save the work and finish the return with `retry`.
3. Both rooms end up free and the task commits remain on their branches.

### 12H — Publish 0.8.0 with release notes

Review the changes since `v0.7.0` and include `docs/releases/v0.8.0.md`
in the release commit. Use the same notes on GitHub. Lead with the
breaking CLI changes and show how to update a 0.7.0 script.

- Map removed commands and options to the new workflow. Show how
  `setup SOURCE --rooms N` becomes `pool create SOURCE N` and how
  session commands replace manual tokens. Explain `room`, `status` and `pool`.
- Highlight interactive branch removal, Python JSON import, the new
  `on-book` default for new repositories and the revised quick start.
  Explain which settings existing pools retain.
- Cover installation, verification and rollback. Have users finish
  bookings with the original client and back up the stopped pool and
  clones before upgrading. Include 0.8.0 installation steps in the tagged
  guide and link to that version from the notes.

Follow the [release checklist](../../releases.md#prepare-a-release).

1. Extend the [upgrade rehearsal](../../../tests/upgrade-060.sh) to cover the
   checksum-verified 0.7.0 binary and the packaged candidate. Verify
   history, sync settings and unpublished commits through an upgrade,
   binary rollback and a full restore.
2. Run the full checks below in a clean checkout and repeat the 12G pilot
   with the packaged build. Record the full commit ID, green CI results
   and checksum. Obtain approval to tag that exact commit as `v0.8.0`.
3. Create the approved tag and run
   [Publish Linux release](../../../.github/workflows/release.yml) on it.
   Verify the published notes and download `git-inn-v0.8.0-linux-x86_64`
   and `SHA256SUMS`. Check the digest, install into a fresh prefix, compare
   the embedded commit with the tag and repeat the README walkthrough.
4. Run `bash tests/mise.sh 0.7.0 0.8.0` to check the upgrade and switch
   back. Make the verified release the default in the README and
   installation guide. Record the release URL and results.

## Verification for each change

Review each substage, fix findings and rerun the relevant checks. Record
the tested revision and results in the PR. Use disposable pools, local
remotes and temporary installation prefixes. Check modified links and
examples in the same change. Test behavior changes on both launchers.

Keep [Linux CI](../../../CONTRIBUTING.md#reproduce-linux-ci) coverage and the target of at most one minute
per regular job, preferably under 30 seconds. Before release, run the full
suite including the [isolated sandbox trial](../../integrations/sandbox.md).

```sh
make test verify demo mutation property-mutation
make integration-native
make integration
make check-completions CLI=./bin/git-inn
make check-cli-probe check-mcp
make check-docs check-version check-package
make sandbox
```

## Previous work

[Stage 11 plan](../stage-11/plan.md) · [Stage 10 plan](../stage-10/plan.md) ·
[Stage 9 plan](../stage-9/plan.md) · [Stage 8 plan](../stage-8/plan.md) ·
[Stage 7 plan](../stage-7/plan.md) · [Stage 6 plan](../stage-6/plan.md)
