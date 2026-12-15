# Stage 7 Linux sandbox trial

## Trial results

On 2026-12-13 the integrated build at
[`b2d3e74`](https://github.com/bazer/the-git-inn/commit/b2d3e74fb5fa89ee0a288f6af47da5b113463d32)
passed `make sandbox` on Linux 7.3.8 with Bubblewrap 0.13.1, Bend 2.0.41,
Git 2.56.1 and SQLite 3.55.0. The host created the disposable pool, made
topic commits and inspected the final state. The installed client ran the
following operations in separate sandboxes.

- Local diagnosis passed and `instructions` printed seven lines. The
  [guide test](../../../tests/instructions.sh) also ran the exact generated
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
The [diagnostic fixtures](../../../tests/sandbox.sh) separately simulate missing
or denied tools. The namespace trial uses a local remote and does not
certify a particular editor's allowlist, credential helper or network host.
