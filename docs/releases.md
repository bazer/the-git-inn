# Release checklist

## Prepare a release

Use a clean checkout and the [CI toolchain](../CONTRIBUTING.md).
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

For 0.8.0, download both original Linux x86-64 binaries from
[0.6.0](https://github.com/bazer/the-git-inn/releases/tag/v0.6.0) and
[0.7.0](https://github.com/bazer/the-git-inn/releases/tag/v0.7.0).
Pass absolute paths to enable both offline rehearsals.

```sh
INN_TEST_060=/path/to/git-inn-v0.6.0-linux-x86_64 \
INN_TEST_070=/path/to/git-inn-v0.7.0-linux-x86_64 make check-package
```

The [upgrade test](../tests/upgrade-060.sh) checks each published digest
and embedded revision. In disposable pools it keeps a room booked to test
session continuity, complete history, sync settings and an unpublished
commit through upgrade, binary rollback, cold restore and re-upgrade.
For working pools, [finish bookings first](installation.md#upgrade-an-existing-pool).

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

Compare the published notes with the reviewed file. Download both files from
the release into an empty directory and follow the
[installation steps](installation.md#install-or-upgrade) using a fresh temporary prefix
instead of `$HOME/.local`. Check `command -v git-inn`, the downloaded digest
and `git inn --version --details` against the approved tag, commit, compiler
and schema. From outside the checkout, use a trusted local bare repository
and set `source` to its absolute path and `base` to its base branch.

```sh
(
set -eu
unset REPO_POOL
trial=$(mktemp -d)
git inn --pool "$trial/pool" pool create "$source" 1 --base-branch "$base"
cd "$trial/pool"
git inn book smoke --session verify
git inn resume --session verify
git inn leave --session verify
git inn doctor --json
)
```

Verify the same claimed reservation, then a free room and healthy pool.
Repeat the [README walkthrough](../README.md) with the installed asset.

From a checkout with the reviewed release tags, run the
[mise check](../tests/mise.sh) with Bash, mise, Git, curl, awk and GNU coreutils.
It uses a temporary home outside the checkout and needs network access.
After publication, verify the upgrade and switch back.

```sh
bash tests/mise.sh 0.7.0 0.8.0
```

At each step check the release digest, tag commit and both CLI entry points.
Record the release and workflow URLs, downloaded SHA-256, identity, mise
version and sanitized results in the issue for the tested release.
After verification, make 0.8.0 the default in the [README](../README.md)
and [installation guide](installation.md).
