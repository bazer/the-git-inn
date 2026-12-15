# 🛎️ The Git Inn

*A Bend & Breakfast for Git clones.*

The Git Inn lets developers and coding agents share a pool of local Git clones.
Give each task a clean checkout, work on a branch, then return the clone for
the next guest. If two agents ask for the last available clone at the same
time, only one gets the reservation.

```sh
git inn status
git inn book "Fix the checkout flow"
```

The client runs on Linux. It uses [Bend](https://github.com/bendlang/bend)
for the CLI, Git operations and reservation rules, with SQLite for local
storage. It runs without a server or a background process.

**Experimental** — Try it with disposable, independent clones on a
local filesystem. Read the [sandbox trial](docs/sandbox.md) and
[upgrade notes](docs/guide.md#storage-and-concurrency) before using it
on a working project. Never register the same clone with two pool managers.

## Install

On Linux x86-64, install a published release [with mise](docs/releases.md#install-with-mise)
or [manually](docs/releases.md#install-or-upgrade). Both methods use the
same binary. Follow the steps below to build from source, including from
`main` between releases.

Start with [Bend 2.0.41](https://github.com/bendlang/bend/releases/tag/v2.0.41),
Git, GNU Make, Clang 14 or newer, C development files and SQLite 3.46 or newer
with JSON support. The [setup guide](docs/guide.md#requirements) covers the
remaining tools and the source launcher. The first build downloads
[pinned Bend packages](docs/stage-9-dependencies.md). A populated cache
also supports offline builds.

```sh
git clone https://github.com/bazer/the-git-inn.git
cd the-git-inn
make install
export PATH="$HOME/.local/bin:$PATH"
git inn --version
git inn -h
```

Git finds the installed `git-inn` executable on your `PATH`. You can also run
`git-inn --help` directly. The compiled executable runs without Bend.
[Optional shell completions](docs/guide.md#shell-completions) support both
forms in Bash, Zsh and Fish.

## Set up a pool

From the parent directory, choose a new pool path and a trusted repository.
This example creates three independent clones and prints project instructions.

```sh
git inn --pool ./team-pool setup https://github.com/bazer/the-git-inn.git --rooms 3
cd team-pool
git inn instructions
```

By default, booking fetches the latest base branch and returning a room
works offline. Use `git inn expand --rooms 6` to grow to six rooms in total.
For an existing repository, preview an offline return policy with
`git inn repo set-sync backend on-claim --dry-run`. Replace `backend` with
the local name from `git inn repo list`. After returning its rooms,
run the same command without `--dry-run` to apply the change.
See [synchronization policies](docs/guide.md#fast-forward-synchronization).

## Book a room

For an existing pool with one repository, run these commands from its root.
Use the same `CODEX_THREAD_ID` in each shell. Other clients can add
`--session NAME` to each command with a stable, unique name.

```sh
git inn book "Fix the checkout flow"
git inn resume
git inn leave
```

In a terminal, `book` prints the room and its full path.

```text
Booked repo-0 (claimed)
/work/team-pool/repo-0
```

For scripts, use `git inn book "Fix the checkout flow" --json` or redirect
stdout. Both forms return JSON. Work on a task branch in the path returned
by `book`. Use `resume` in a new shell or to refresh the heartbeat. Save
your changes before `leave`. If an operation is blocked or interrupted,
confirm the previous process and its Git commands have stopped, resolve
the cause and run `git inn retry`.

Run `git inn instructions` to print seven lines for your project. Supply
`--repo NAME` in a pool with multiple repositories. The
[user guide](docs/guide.md#agent-instructions) covers explicit pool selection.

In a sandbox, allow the installed `git-inn` executable and run
`git-inn doctor --sandbox` to check local access. You can invoke
`git-inn book "Fix the checkout flow"`, `git-inn resume` and `git-inn leave`
directly. See the [required permissions](docs/sandbox.md#host-permissions).
To run Git in the booked clone from a fresh shell, use
`dir=$(git inn room --path) && git -C "$dir" status --short --branch`.
Use `git inn room --json` for the exact path and structured metadata.

### Low-level example for scripts

This example uses a temporary pool and a local remote. It needs `jq` to read
the reservation. Run the blocks in the same shell.

```sh
demo=$(mktemp -d)
git init -q -b main "$demo/seed"
git -C "$demo/seed" config user.name Demo
git -C "$demo/seed" config user.email demo@example.invalid
git -C "$demo/seed" commit -q --allow-empty -m "Open the inn"
git clone -q --bare "$demo/seed" "$demo/server.git"
git clone -q "$demo/server.git" "$demo/room-404"

export REPO_POOL="$demo/pool" REPO_POOL_OWNER=demo
git inn init --name demo --time-zone Europe/Madrid
git inn repo add backend
git inn checkout add backend "$demo/room-404"
```

Push a new commit to the local remote. When you claim the clone, The Git Inn
fetches the base branch and fast-forwards it to the new commit.

```sh
git -C "$demo/seed" commit -q --allow-empty -m "Restock the minibar"
git -C "$demo/seed" push -q "$demo/server.git" main

claim=$(git inn claim auto --repo backend --task "Fix the checkout flow")
room=$(printf '%s' "$claim" | jq -er .checkout)
token=$(printf '%s' "$claim" | jq -er .token)
workdir=$(printf '%s' "$claim" | jq -er .path)
git -C "$workdir" log -1 --oneline
git inn status --table
```

Use the returned path for your work. Keep the token private. The owner and
token must match for a heartbeat, recovery or release. A stale heartbeat
never makes a room available to another guest.

```sh
git inn heartbeat "$room" --token "$token"
git inn release "$room" --token "$token"
git inn history "$room" --details --include-heartbeats
unset claim token REPO_POOL REPO_POOL_OWNER
```

The demo leaves the files under `$demo`. Try `git inn status --watch` from
inside the clone to see how pool discovery works. Press `q` to quit.

## How reservations work

A claim records the reservation before fetching. A release checks for local
changes and can switch back to the base branch. Your work branches and
commits stay in the clone. If a Git operation fails, the reservation remains
with its owner until they [recover it](docs/guide.md#recovery).

The project includes [24 reservation laws](proofs/LAWS.bend),
[Git decision proofs](proofs/SYNC_PROOF.bend) and
[session proofs](proofs/SESSION_PROOF.bend). BendTT checks the model.
[Generated histories](docs/stage-9-properties.md) test combinations of
bookings, interruptions and retries and print a replay command on failure.
Integration tests exercise real Git processes, SQLite transactions, competing
claims, crashes and the terminal.

- [User guide](docs/guide.md) covers configuration, sync, watch mode, history,
  recovery, storage and import.
- [Example agent instructions](AGENTS.example.md) describe how to use a
  reservation throughout a session.
- [Development and testing](docs/guide.md#development-and-testing) explains
  how to run the proofs and integration suites.
- [Maintenance preview](docs/guide.md#maintenance-preview) explains how to
  inspect stalled operations and merged branches without changing a pool.
- [Branch removal](docs/guide.md#remove-reviewed-local-branches) covers
  explicit selection, dry runs and the limits of concurrent manual edits.
- [0.7.0 release notes](docs/releases/v0.7.0.md) cover changes since 0.6.0
  and how to upgrade a pool.
- [T3 Code](docs/t3.md) shows how to verify the booked clone before Git or PR actions.
- [Stage 11](PLAN.md) proposes a [simpler CLI](docs/stage-11-cli.md) for booking,
  finding and returning rooms. [Stage 10](docs/stage-10-plan.md) covers pool
  maintenance, room returns, shell and T3 integration, upgrades and preparation
  for 0.7.0.
  [Stage 9](docs/stage-9-plan.md) records the Bend library evaluations,
  including the optional CLI and MCP experiments.
  The [Stage 8 plan](docs/stage-8-plan.md) covers pool operations and the first
  Linux release. The [Stage 7 plan](docs/stage-7-plan.md) records the session workflow.
- [Fast status](docs/fast-status.md) reads reservations without inspecting Git.
  [Full status](docs/stage-9-inspection.md) can inspect four rooms at once.

## License

[MIT](LICENSE) © 2026 Sebastian Öberg

*Please leave your checkout as you would like to find it.*
