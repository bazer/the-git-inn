# Install The Git Inn

For the [current walkthrough](../README.md), [build from source](#build-from-source).
The published 0.7.0 binary uses the [0.7.0 guide](https://github.com/bazer/the-git-inn/blob/v0.7.0/docs/guide.md).
Install it [with mise](#install-with-mise) or [manually](#install-or-upgrade).
For 0.8.0, use the source build until the v0.8.0 assets are available on
[GitHub Releases](https://github.com/bazer/the-git-inn/releases).

Already using a pool? [Prepare for the upgrade](#upgrade-an-existing-pool)
before replacing any executable.

## Requirements

The supported target is Linux x86-64 with glibc 2.39 or newer. Builds use
Ubuntu 24.04. Install Git, GNU coreutils, findutils, util-linux `flock` and a shared
`libsqlite3.so.0` with JSON support and `json_pretty` (SQLite 3.46+).
Check your SQLite version separately because the distribution's default
library may be older. Set `BEND_LIBSQLITE` to an absolute library path
to select a newer copy. Watch mode needs `/proc` and `stty`. Install
tzdata for local time zones. The executable runs without Bend or Clang.

For parallel native inspection, put util-linux `setpriv` with `--pdeathsig`
support and coreutils `true` on `PATH`. If the capability check fails, full
status and ordinary doctor inspect one checkout at a time without parent-death
cleanup.

Use independent clones on a local filesystem. Keep each clone under one
pool manager. Linked worktrees and moving a pool are unsupported.

## Build from source

Install [Bend 2.0.41](https://github.com/bendlang/bend/releases/tag/v2.0.41),
GNU Make, Clang 14 or newer and Linux C development files. The first build
downloads packages. Keep `~/.bend/lib` for offline builds. See
[Contributing](../CONTRIBUTING.md) for toolchain setup and tests.

```sh
git clone https://github.com/bazer/the-git-inn.git
cd the-git-inn
git rev-parse HEAD
make install
export PATH="$HOME/.local/bin:$PATH"
git inn --version --details
git inn -h
```

Compare the printed commits. Short help should list `pool`. Check
`git inn help commands` for `pool create`. For a separate installation,
use `make install PREFIX="$HOME/tools"` and put
`$HOME/tools/bin` first on `PATH`. Git finds `git-inn` there. Use
`git inn -h` or `git-inn --help` because Git handles `git inn --help` itself.

## Install with mise

[Activate mise](https://mise.jdx.dev/getting-started.html) and run this
outside a project to set your account default. Use the full GitHub backend
name and keep `bin=git-inn` so Git finds the command.

```sh
mise use -g 'github:bazer/the-git-inn[bin=git-inn]@0.7.0'
mise which git-inn
mise exec -- git inn --version --details
```

Once 0.8.0 is published, select it with
`mise use -g 'github:bazer/the-git-inn[bin=git-inn]@0.8.0'`.
Repeat the 0.7.0 pin to switch back after checking schema compatibility.
Project settings and earlier entries on `PATH` can override the default.
Use `mise exec --` in scripts without shell activation.

## Install or upgrade

In an empty directory, select the published tag. For 0.8.0 use
`tag=v0.8.0` once published. Stop if any command fails. The checksum
detects corruption and depends on trusting the release page.

```sh
set -e
tag=v0.7.0
asset="git-inn-$tag-linux-x86_64"
url="https://github.com/bazer/the-git-inn/releases/download/$tag"
curl -fLO "$url/$asset"
curl -fLO "$url/SHA256SUMS"
sha256sum --check SHA256SUMS
install -Dm755 "$asset" "$HOME/.local/bin/git-inn"
export PATH="$HOME/.local/bin:$PATH"
git inn --version --details
```

## Identify a build

Outside the source checkout, check which executable each entry point runs.

```sh
command -v git-inn
git-inn --version --details
git inn --version --details
git inn -h
```

`git inn --version` prints the program name and version from [VERSION](../VERSION).
Run `git inn --version --details` to see the full commit, Bend compiler
version and latest supported database schema. Compare the release number
with the tag without its leading `v` and the commit with
`git rev-parse 'vX.Y.Z^{commit}'` in a clone with the release tag.

The launcher reads HEAD from its own checkout. Native builds embed that
identity at compile time. The commit identifies the base revision, including
when there are uncommitted changes. A source archive or build without
readable Git metadata reports `commit unknown`. Running the binary in
another repository never changes it.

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

With 0.8.0, type <!-- docs:skip -->`git inn pool set-sync on` and press Tab
to complete `on-book`. Try <!-- docs:skip -->`git-inn book "my task" --ses`
to complete `--session`. All three shells use a static helper that requires
Bash 4 or newer at `/bin/bash`. It never runs Git or Git Inn, reads a pool
or contacts a remote. Type paths and session names yourself.

To update, copy the files again and start a fresh shell. To remove them,
delete any source line you added, remove the copied files and start
a fresh shell. Leave Git's own completion enabled.

## Upgrade an existing pool

1. Read the release notes for your target version. Save work and finish
   bookings with the original client. An old booking without a verified
   session stays occupied. Keep the executable and its build details.
2. [Back up the stopped pool and clones](#back-up-and-restore-a-pool).
   Upgrade all clients together, including source launchers and scheduled
   jobs. Update scripts before restarting them.
3. [Verify the build](#identify-a-build) and follow the checks below.
   Versions 0.6.0, 0.7.0 and 0.8.0 support schema 5. Existing policies
   stay in place. The candidate displays `on-claim` as `on-book` and
   `ff-only` as `both`. New repositories default to `on-book`.
   With `--sync none`, Git Inn skips fetching. The `room` command can
   still verify a bound remote.

Opening schema 1–4 with a normal command such as `status` automatically
migrates to schema 5 in a transaction. Clients supporting only an earlier
schema cannot reopen it. There is no in-place downgrade.

For a compatible rollback, stop all clients and reinstall the saved binary.
Check health and history again. This retains later events and Git changes.
To recover an earlier state or use a client that cannot read the upgraded
schema, restore the complete backup.

## Back up and restore a pool

With the original client, privately record the pool root, database path,
time zone, room paths, policies and complete history. Run these commands from the pool.

```sh
git inn doctor --json
git inn status --details
git inn history --details --include-heartbeats --limit 0
```

For inventory with **0.6.0 or 0.7.0**, use <!-- docs:skip -->`git inn repo list`
and <!-- docs:skip -->`git inn checkout list`. With 0.8.0 use `git inn pool`.
The usual history view shows only 30 final events.

Stop all clients, watches, automation and Git processes using the
pool or its clones. Keep them stopped until the checks below pass.

1. From outside the pool, create a new private backup directory on trusted
   storage. Save the entire pool root, including the hidden data directory,
   SQLite WAL and sidecars, locks, rooms and their hidden Git directories.
   Save any external registered clones at the same time. Record their original
   absolute paths. Backups contain credentials and unpublished work.
2. Check the copy before opening the original with a new binary. For a pool
   containing all its clones, the following Bash example uses GNU `cp` and
   the SQLite CLI. Set `pool` and `backup` to absolute paths. The backup must
   be outside the pool and must not exist yet.

   ```sh
   set -eu
   umask 077
   mkdir -m 700 -- "$backup"
   cp -a -- "$pool" "$backup/pool"
   sqlite3 -readonly "$backup/pool/.repo-pool-bend/pool.db" \
     'PRAGMA user_version; PRAGMA integrity_check; PRAGMA foreign_key_check;'
   ```

   Expect the original version (5 for a schema 5 pool), then `ok` and no
   further rows. Check the copies of the clones too. Never run the client
   against the backup. Its paths still point at the original locations.
3. Upgrade all clients together. Run `git inn --pool "$pool" doctor --json`
   with the new binary, then compare status, configuration and history with
   the original records. Verify schema 5 with the same SQLite checks on the
   live database. Resolve any discrepancy before resuming work.
4. To restore the backup, stop every process again. Preserve the upgraded pool and
   clones separately, including any newer work. Move them aside intact.
   Restore the saved directories to their **original, now absent** paths
   with `cp -a -- "$backup/pool" "$pool"` and the equivalent for each external
   clone. Never overlay a newer database or reuse its WAL. Check ownership,
   mode 0700 on `.repo-pool-bend`, markers and the original schema and
   integrity before starting the old binary. Run the old client's doctor,
   compare status and history and reconcile any later work before reopening.
   Changing `user_version` by hand cannot undo a migration.
