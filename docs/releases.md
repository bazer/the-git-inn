# Linux binaries

Choose a release with a Linux asset on [GitHub Releases](https://github.com/bazer/the-git-inn/releases).
The supported target is Linux x86-64 with glibc 2.39 or newer. Builds use
Ubuntu 24.04. Install Git, GNU coreutils, findutils, util-linux `flock` and a shared
`libsqlite3.so.0` with JSON support and `json_pretty` (SQLite 3.46+).
Check your SQLite version separately because the distribution's default
library may be older. Set `BEND_LIBSQLITE` to an absolute library path
to select a newer copy. Watch mode needs `/proc` and `stty`. Install
tzdata for local time zones. The executable runs without Bend or Clang.

## Upgrading from 0.6.0

Read the [0.7.0 notes](releases/v0.7.0.md) and
[back up the stopped pool](#back-up-and-restore-a-pool). Both releases
use schema 5. Keep a copy of the previous executable and its build details.
Choose a published build [with mise](#install-with-mise) or follow the
[manual steps](#install-or-upgrade) to replace a standalone binary.
The installed 0.6.0 client needs no new commands to perform the upgrade.

Check `git inn --version --details` outside the source checkout. Run
`git inn doctor --json` in the pool and compare reservations and history.
Use the original session when resuming an existing booking. To switch
back to 0.6.0, stop clients again and restore the old executable. This
preserves subsequent history. Changing executables cannot restore a
removed branch or undo a Git operation. Use the complete backup if you
need to recover the earlier pool state.

## Upgrading to 0.6.0

Read the [0.6.0 release notes](releases/v0.6.0.md) before upgrading.
New pools can use `setup` and `expand` with independent
clones. The session workflow adds `book`, `resume`, `room`, `leave` and
`retry`. Setup defaults to `on-claim` for offline returns. Low-level
`repo add` still defaults to `ff-only`, which fetches on both operations.

Existing pools can [change synchronization](guide.md#fast-forward-synchronization)
in place with `repo set-sync`. The [maintenance preview](guide.md#maintenance-preview)
reports stalled operations and local branch evidence without deleting anything.
Session commands now print short results in a terminal. Scripts that allocate a
pseudo-terminal should pass `--json`. Redirected output and `room --json` retain
their structured format. The [T3 example](t3.md) verifies a worker's checkout
and documents manual selection for PR actions.

**Breaking storage change.** [Back up first](#back-up-and-restore-a-pool).
Opening schema 4 with a normal command such as `status` automatically
migrates to schema 5 in a transaction. The new schema permits `both` and
`on-claim` while preserving existing policies, reservations and history.
Check the schema in `--version --details` even for builds with the same
version number. Schema 4 clients reject the new database. Stop old workers,
including source launchers and scheduled jobs, and upgrade them together.
There is no in-place downgrade.

## Install with mise

The [mise GitHub backend](https://mise.jdx.dev/dev-tools/backends/github.html)
downloads the Linux x86-64 executable directly from this project's releases.
The runtime requirements above still apply. [Install and activate mise](https://mise.jdx.dev/getting-started.html)
in your shell. For a first installation, run the following outside a project.
The `-g` option sets your account default. The `bin` option gives Git the
executable name it expects.

```sh
mise use -g 'github:bazer/the-git-inn[bin=git-inn]@0.6.0'
mise which git-inn
mise exec -- git inn --version --details
```

In an activated shell, check `command -v git-inn`, `git-inn --version --details`
and `git inn --version --details`. Compare the commit with the release tag.
A project can override the default. A [development build](../README.md#install)
from `make install` in `~/.local/bin` can also precede mise on `PATH` and
report the same version with a different commit. Use `mise exec --` for
scripts without shell activation. Check the [manual route](#install-or-upgrade)
if you need to verify a download independently before installing it.

### Upgrade or select an earlier version

Preview an [upgrade](https://mise.jdx.dev/cli/upgrade.html) from outside a
project. `--bump` allows mise to update the pinned version.

```sh
mise upgrade --global --bump --dry-run github:bazer/the-git-inn
```

Read the release notes and [back up the pool](#back-up-and-restore-a-pool).
Stop clients and watches. Upgrade all workers together. Keep the previous
binary available with `--no-prune`.

```sh
mise upgrade --global --bump --no-prune github:bazer/the-git-inn
mise exec -- git inn --version --details
```

Automatic selection can skip a new release or report no eligible version.
The [minimum release age](https://mise.jdx.dev/configuration/settings.html#minimum_release_age)
defaults to 24 hours in mise 2026.12.8. An exact version bypasses that delay.
To select a specific published build, repeat the installation command with
its version. For example, use the original `@0.6.0` pin to switch back.
Check schema compatibility first. Selecting a binary leaves the database
untouched. Follow the restore procedure if the previous client cannot use
the current pool. Check all client paths and restart watches after switching.

The [mise registry](https://mise.jdx.dev/contributing/registry.html) reserves
short names for widely adopted tools. The Git Inn is below the project's
usual threshold of 5,000 stars at the Stage 10 review. Use the full
`github:bazer/the-git-inn` identifier.

## Install or upgrade

For an upgrade, complete the [backup](#back-up-and-restore-a-pool) before
replacing the executable. Install all clients at the same time.

In an empty directory, replace `vX.Y.Z` with the release tag. Stop if any
command fails. Check the SHA-256 digest before running the binary.

```sh
set -e
tag=vX.Y.Z
asset="git-inn-$tag-linux-x86_64"
url="https://github.com/bazer/the-git-inn/releases/download/$tag"
curl -fLO "$url/$asset"
curl -fLO "$url/SHA256SUMS"
sha256sum --check SHA256SUMS
install -Dm755 "$asset" "$HOME/.local/bin/git-inn"
export PATH="$HOME/.local/bin:$PATH"
git inn --version --details
```

Compare the release number and commit with the tag and release notes.
The checksum detects corruption and depends on trusting the release page.
See [storage and concurrency](guide.md#storage-and-concurrency) before opening a pool.

## Back up and restore a pool

Before installing a new client, save work and return rooms where possible.
Record the old executable and its build details. With that client, review
`status --details`, `checkout list` and `history --details --include-heartbeats`
privately. Stop all clients, watches, automation and Git processes using the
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

   Expect the original version (4 for a schema 4 pool), then `ok` and no
   further rows. Check the copies of the clones too. Never run the client
   against the backup. Its paths still point at the original locations.
3. Upgrade all clients together. Run `git inn --pool "$pool" doctor --json`
   with the new binary, then compare status, configuration and history with
   the original records. Verify schema 5 with the same SQLite checks on the
   live database. Resolve any discrepancy before resuming work.
4. To roll back, stop every process again. Preserve the upgraded pool and
   clones separately, including any newer work. Move them aside intact.
   Restore the saved directories to their **original, now absent** paths
   with `cp -a -- "$backup/pool" "$pool"` and the equivalent for each external
   clone. Never overlay a newer database or reuse its WAL. Check ownership,
   mode 0700 on `.repo-pool-bend`, markers and the original schema and
   integrity before starting the old binary. Run the old client's doctor,
   compare status and history and reconcile any later work before reopening.
   Changing `user_version` by hand cannot undo a migration.

## Prepare a release

Use a clean checkout and the [CI toolchain](guide.md#reproduce-linux-ci).
Set [VERSION](../VERSION) to `X.Y.Z` and include the reviewed notes in
`docs/releases/vX.Y.Z.md` in the release commit. Run
`make check-package` for a local rehearsal without tagging or publishing.
It checks mismatched inputs and runs the same packaging script as
`make package TAG=vX.Y.Z REVISION="$(git rev-parse HEAD)"`. The output is
`bin/vX.Y.Z/git-inn-vX.Y.Z-linux-x86_64` and `SHA256SUMS`. The script
installs a copy in a temporary prefix, initializes a disposable pool and
compares the executable's metadata with the selected commit, compiler
and SQLite schema. The staged executable also books, resumes and returns
a room outside the checkout. The rehearsal runs migrations and a cold
restore against the packaged copy.

For the 0.7.0 rehearsal, also supply the original Linux x86-64 executable
from [0.6.0](https://github.com/bazer/the-git-inn/releases/tag/v0.6.0).
Use an absolute path to the downloaded file. A build from a newer commit
can report the same version but has different bytes.

```sh
INN_TEST_060=/path/to/git-inn-v0.6.0-linux-x86_64 make check-package
```

The [offline upgrade test](../tests/upgrade-060.sh) checks the published
digest before running that binary. It switches a temporary installation
between the two builds with a room still booked. It checks the reservation,
history and an unpublished topic commit through a binary rollback, then
restores a stopped pool to its original path and upgrades it again.

Before tagging, confirm all of the following.

- Review the combined changes and candidate notes. Confirm the version,
  full commit and a clean `git status --porcelain` before and after testing.
- Require green Linux proofs, native and source jobs on that revision.
  Follow the [local checks](../PLAN.md#verification-for-each-change),
  including the sandbox, then repeat the [pilot](pilot.md) with the package.
- Verify `sha256sum --check SHA256SUMS` in the output directory. Compare
  `--version --details` with VERSION, the full SHA, Bend 2.0.41 and schema 5.
  Record results and resolve blockers in the issue for that release, as in
  [0.7.0](https://github.com/bazer/the-git-inn/issues/68).
  Obtain explicit approval for that exact tag and commit.

After approval, create the matching tag at the tested commit. Explicitly
dispatch [Publish Linux release](../.github/workflows/release.yml) on that
tag with `gh workflow run release.yml --ref vX.Y.Z`. Pushing a tag alone
does nothing. The read-only job reruns the checks and packages the tested
binary. Only the publication job can write releases. It rechecks the digest
and remote tag, then uploads both files with the reviewed release notes
and a link to the exact build commit.

## Verify the published asset

Download both files from the release into an empty directory and follow the
[installation steps](#install-or-upgrade) using a fresh temporary prefix
instead of `$HOME/.local`. Check `command -v git-inn`, the downloaded digest
and `git inn --version --details` against the approved tag, commit, compiler
and schema. From outside the checkout, use a trusted local bare repository
and set `source` to its absolute path and `base` to its base branch.

```sh
trial=$(mktemp -d)
git inn --pool "$trial/pool" setup "$source" --base-branch "$base" --rooms 1
cd "$trial/pool"
git inn book smoke --session verify
git inn resume --session verify
git inn leave --session verify
git inn doctor --json
```

Verify the same claimed reservation, then a free room and healthy pool.

From a checkout with the reviewed release tags, run the optional
[mise check](../tests/mise.sh) with Bash, mise, Git, curl, awk and GNU coreutils.
It uses a temporary home outside the checkout and needs network access.
The first command verifies the baseline today. Run the second after 0.7.0
is published. It selects the exact upgrade target, then switches back.

```sh
bash tests/mise.sh 0.6.0
bash tests/mise.sh 0.6.0 0.7.0
```

At each step check the release digest, tag commit and both CLI entry points.
Record the release and workflow URLs, downloaded SHA-256, identity, mise
version and sanitized results in the issue for the tested release.
A local rehearsal cannot verify a published asset.
