# Running The Git Inn in a Linux sandbox

Allow the installed `git-inn` executable at its absolute path. Call it
directly with the same stable `CODEX_THREAD_ID` in each process, or add
`--session NAME` to each session command. When discovery is ambiguous,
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
| Status | Local Git, checkout files and markers for full status. No remote access. |
| Book and retry a claim | Write access to pool data, checkout marker and lock files, worktree and Git directory. Access to the configured remote for synchronized repositories. |
| Resume | Write access to the pool database and checkout lock, plus local Git inspection. |
| Leave and retry a return | Local writes as for booking. Only two-way synchronization needs the remote during return. |

Provide the Git configuration, transport programs, host keys and
noninteractive authentication appropriate for the selected remote. Keep
secrets out of command arguments and shared instructions. A local file
remote needs filesystem access. Network remotes may require DNS and
connections to the relevant Git host. Read the [user guide](guide.md)
for tool requirements and the low-level workflow.

## Reproducing the trial

Run `make sandbox` on Linux with Bubblewrap, Python 3 and unprivileged user
namespaces available. The [harness](../tests/sandbox.py) stages the compiled
binary outside the checkout. Each invocation gets fresh namespaces, an
empty home, no network interface to the host, read-only system programs,
a read-only installation and one writable pool path with spaces. The local
bare remote is mounted read-only when online and omitted when offline.
The harness checks the result from outside the sandbox. It never gives
the CLI a caller-managed token or a file containing a previous response.

The trial exercises both entry points, pool setup, sandbox diagnosis,
the seven-line guide, expansion during an active booking, two sessions, a lost booking
response, a dirty return and recovery, offline returns, and a blocked
claim with a failed retry followed by recovery. It verifies both topic
commits and the final pool health. This is a Linux namespace test against
a local remote. It does not certify a particular editor's allowlist,
credential helper or access to a network host.
