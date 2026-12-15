# Running The Git Inn in a Linux sandbox

Allow the installed `git-inn` executable at its absolute path. Call it
directly with one stable identity per worker. The client checks
`--session NAME`, then `CODEX_THREAD_ID`, then `GIT_INN_SESSION`. When discovery is ambiguous,
put `--pool '/absolute/pool path'` before the command and pass `--repo NAME`
to `book`. A project can generate a short guide with `git inn instructions`.

```sh
git-inn book "Improve checkout messages"
git-inn status
git-inn resume
git-inn leave
```

Work in the returned checkout on a task branch. Save your changes before
leaving. If a response was lost, repeat the same booking. If a claim or
return stopped, confirm the prior process and its Git commands stopped,
resolve the cause and run `git-inn retry`.

## Host permissions

An executable allowlist controls which command the caller can start.
Filesystem, subprocess and network permissions remain subject to the
host's policy. Use trusted clones and Git configuration. Git may run
hooks, filters, transports and credential helpers.

| Operation | Resources |
| --- | --- |
| All | Installed binary, loader, system libraries including SQLite, coreutils, find and util-linux flock on PATH and read access to the selected pool. Allow SQLite WAL and shared-memory files in the private pool directory. |
| Discovery from a checkout | Git and read access to its repository and marker. An explicit pool path avoids discovery through Git. |
| Full status and ordinary doctor | Local Git, checkout files and markers. Optional `setpriv --pdeathsig` and `true` enable [bounded parallel reads](stage-9-inspection.md#interruption). Without them, inspection runs serially. Use `status --fast` for reservations without per-room probes. |
| Room | Read access to the private binding, marker, checkout and local Git configuration. No fetch or heartbeat. |
| Pool creation and expansion | Write access to the destination, private staging area and new clones. Read access to the clone source, including network access for network remotes. |
| Book and retry a claim | Write access to pool data, checkout marker and lock files, worktree and Git directory. Access to the configured remote for synchronized repositories. |
| Resume | Write access to the pool database and checkout lock, plus local Git inspection. |
| Leave and retry a return | Local writes as for booking. Only two-way synchronization needs the remote during return. |

The client computes SHA-256 internally. Only tests and release verification
need `sha256sum`. See the [helper measurements](stage-9-helpers.md) for
the executable list by operation.

Provide the Git configuration, transport programs, host keys and
noninteractive authentication appropriate for the selected remote. Keep
secrets out of command arguments and shared instructions. A local file
remote needs filesystem access. Network remotes may require DNS and
connections to the relevant Git host. Read the [user guide](guide.md)
for tool requirements and the session workflow.

## Reproducing the trial

Run `make sandbox` on Linux with Bubblewrap, Python 3 and unprivileged user
namespaces available. The [harness](../tests/sandbox.py) stages the compiled
binary outside the checkout. Each invocation gets fresh namespaces, an
empty home, no network interface to the host, read-only system programs,
a read-only installation and one writable pool path with spaces. The local
bare remote is mounted read-only when online and omitted when offline.
The harness checks the result from outside the sandbox. It never gives
the CLI a caller-managed token or a file containing a previous response.

## Trial results

On 2026-12-13 the integrated build at
[`b2d3e74`](https://github.com/bazer/the-git-inn/commit/b2d3e74fb5fa89ee0a288f6af47da5b113463d32)
passed `make sandbox` on Linux 7.3.8 with Bubblewrap 0.13.1, Bend 2.0.41,
Git 2.56.1 and SQLite 3.55.0. The host created the disposable pool, made
topic commits and inspected the final state. The installed client ran the
following operations in separate sandboxes.

- Local diagnosis passed and `instructions` printed seven lines. The
  [guide test](../tests/instructions.sh) also ran the exact generated
  argument lists in separate processes, including a blocked return.
- After losing the first response, repeating `book` returned the same room
  and reservation. Expanding the pool gave a second session its own room.
  Even inside the first checkout, `room --json` selected the second session's
  checkout. Both `git-inn resume` and `git inn resume` worked.
- An unsaved file blocked return and remained intact. After committing it,
  `retry` and the other session's `leave` succeeded with the remote absent.
  The next offline booking and its first retry stayed blocked. Restoring
  the remote let `retry` finish. Both topic commits survived and both rooms
  were free on the base branch.

The harness checked for reservation credentials in both output streams.
The [diagnostic fixtures](../tests/sandbox.sh) separately simulate missing
or denied tools. The namespace trial uses a local remote and does not
certify a particular editor's allowlist, credential helper or network host.
