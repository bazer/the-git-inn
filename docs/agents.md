# Share a pool with agents

Start with an [existing or new pool](getting-started.md). Give each worker a
distinct session and keep it across shells for the whole task. A Codex
thread supplies `CODEX_THREAD_ID` automatically. If workers share a thread
or the ID changes, assign a name such as `worker-red` and pass
`--session worker-red` to every booking, lookup, resume, return and retry.
Use another name for the next worker.

The client checks `--session NAME`, then `CODEX_THREAD_ID`, then
`GIT_INN_SESSION`. In a regular shell without a thread ID, you can run
`export GIT_INN_SESSION=worker-red` in each shell for that worker.
Avoid shared defaults. Session names and tasks are visible to other users.
Keep secrets out of both and never borrow a session from `status`.

## Prepare project instructions

Use `pool` to find the local repository name. Replace the example path and
name below. You can omit `--repo` in a pool with just one repository.

```sh
git inn --pool '/work/team pool' pool
git inn --pool '/work/team pool' instructions --repo backend
```

Review the [seven-line guide](../AGENTS.example.md) printed by the second
command and copy it into the pool's local `AGENTS.md`. It leaves existing
files alone and includes no session name or credentials. The commands
quote the absolute pool path for a POSIX shell, so they also work when
`REPO_POOL` points elsewhere. Only `book` needs the repository selection
during the task.

## Verify your booking before editing

Book a room and check the directory printed by `room`. For example, in
a terminal with a unique Codex thread or a configured shell session, you
might see the following.

```console
$ git inn --pool '/work/team pool' book "Fix login" --repo backend
Booked repo-1 (claimed)
/work/team pool/repo-1
$ git inn --pool '/work/team pool' room
repo-1  example/backend  main
/work/team pool/repo-1
```

Match the absolute path to your booking, even if several clones share a
repository and branch. Open that directory, check `git status --short --branch`
and create a task branch. In a fresh shell, run
`git inn --pool '/work/team pool' resume` and verify the path and branch.
Repeat periodically to refresh the heartbeat. A stale booking remains occupied.
For exact paths in scripts see [automation](automation.md).

To return a room, stop jobs, save your work on the task branch, check Git
status and record the branch and commit. Run
`git inn --pool '/work/team pool' leave` and confirm `free`.

If a booking reply was lost, repeat the same request with the same session.
For a blocked or interrupted booking or return, confirm the previous command
and its Git processes have stopped. Fix the cause, then run
`git inn --pool '/work/team pool' retry` with that session. After booking,
resume and confirm `claimed`. After return, confirm `free`. If ownership
is uncertain, preserve the work and follow [recovery](troubleshooting.md).

See [sandbox access](integrations/sandbox.md), [T3 Code folder selection](integrations/t3.md)
or the [two-worker pilot](pilot.md).
