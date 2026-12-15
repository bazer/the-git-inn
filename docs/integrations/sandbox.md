# Running The Git Inn in a Linux sandbox

Allow the installed `git-inn` executable at its absolute path. Follow the
[agent workflow](../agents.md) with `git-inn` in place of `git inn`.
Use the same pool and session for diagnosis and booking.

## Checking sandbox access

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

## Host permissions

An executable allowlist controls which command the caller can start.
Filesystem, subprocess and network permissions remain subject to the
host's policy. Use trusted clones and Git configuration. Git may run
hooks, filters, transports and credential helpers.

| Operation | Resources |
| --- | --- |
| All | Installed binary, loader, system libraries including SQLite, coreutils, find and util-linux flock on PATH and read access to the selected pool. Allow SQLite WAL and shared-memory files in the private pool directory. |
| Discovery from a checkout | Git and read access to its repository and marker. An explicit pool path avoids discovery through Git. |
| Full status and ordinary doctor | Local Git, checkout files and markers. Optional `setpriv --pdeathsig` and `true` enable [bounded parallel reads](../archive/stage-9/inspection.md#interruption). Without them, inspection runs serially. Use `status --fast` for reservations without per-room probes. |
| Room | Read access to the private binding, marker, checkout and local Git configuration. No fetch or heartbeat. |
| Pool creation and expansion | Write access to the destination, private staging area and new clones. Read access to the clone source, including network access for network remotes. |
| Book and retry a claim | Write access to pool data, checkout marker and lock files, worktree and Git directory. Access to the configured remote for synchronized repositories. |
| Resume | Write access to the pool database and checkout lock, plus local Git inspection. |
| Leave and retry a return | Local writes as for booking. Only `ff-only` needs the remote during return. |

The client computes SHA-256 internally. Only tests and release verification
need `sha256sum`. See the [helper measurements](../archive/stage-9/helpers.md) for
the executable list by operation.

Provide the Git configuration, transport programs, host keys and
noninteractive authentication appropriate for the selected remote. Keep
secrets out of command arguments and shared instructions. A local file
remote needs filesystem access. Network remotes may require DNS and
connections to the relevant Git host. Read the [installation guide](../installation.md)
for tool requirements.

## Reproducing the trial

Run `make sandbox` on Linux with Bubblewrap, Python 3 and unprivileged user
namespaces available. The [harness](../../tests/sandbox.py) stages the compiled
binary outside the checkout. Each invocation gets fresh namespaces, an
empty home, no network interface to the host, read-only system programs,
a read-only installation and one writable pool path with spaces. The local
bare remote is mounted read-only when online and omitted when offline.
The harness checks the result from outside the sandbox. It never gives
the CLI a caller-managed token or a file containing a previous response.
See the [Stage 7 trial results](../archive/stage-7/sandbox.md).
