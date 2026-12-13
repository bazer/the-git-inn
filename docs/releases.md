# Linux binaries

Choose a release with a Linux asset on [GitHub Releases](https://github.com/bazer/the-git-inn/releases).
The supported target is Linux x86-64 with glibc 2.39 or newer. Builds use
Ubuntu 24.04. Install Git, GNU coreutils, findutils, util-linux `flock` and a shared
`libsqlite3.so.0` with JSON support and `json_pretty` (SQLite 3.46+).
Check your SQLite version separately because the distribution's default
library may be older. Set `BEND_LIBSQLITE` to an absolute library path
to select a newer copy. Watch mode needs `/proc` and `stty`. Install
tzdata for local time zones. The executable runs without Bend or Clang.

## Install or upgrade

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
For upgrades, finish active work, stop all clients and back up pool data
before replacing the binary. Update all clients together. Opening the pool
can upgrade its [schema](guide.md#storage-and-concurrency), even on a read.
An earlier binary may be unable to read the upgraded pool.

## Prepare a release

Use a clean checkout and the [CI toolchain](guide.md#reproduce-linux-ci).
Set [VERSION](../VERSION) to `X.Y.Z` in the release commit. Run
`make check-package` for a local rehearsal without tagging or publishing.
It checks mismatched inputs and runs the same packaging script as
`make package TAG=vX.Y.Z REVISION="$(git rev-parse HEAD)"`. The output is
`bin/vX.Y.Z/git-inn-vX.Y.Z-linux-x86_64` and `SHA256SUMS`. The script
installs a copy in a temporary prefix, initializes a disposable pool and
compares the executable's metadata with the selected commit, compiler
and SQLite schema.

After review, create the matching tag at the tested commit. Explicitly
dispatch [Publish Linux release](../.github/workflows/release.yml) on that
tag with `gh workflow run release.yml --ref vX.Y.Z`. Pushing a tag alone
does nothing. The read-only job reruns the checks and packages the tested
binary. Only the publication job can write releases. It rechecks the digest
and remote tag, then uploads both files with generated release notes.
