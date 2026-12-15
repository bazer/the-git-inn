# The Git Inn — Stage 7 plan

> Archived for [Stage 7](https://github.com/bazer/the-git-inn/tree/37825da235100a28a6e825499cce4032d5e7e887). See the [current guides](../../README.md) for usage.

An agent should be able to book a room, resume work in a fresh shell and
return the room with three commands. The target is a seven-line project
guide with no caller-managed token, JSON parsing, temporary file or script.

The [user guide](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#session-commands) describes the Stage 7
commands. See the [isolated trial](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/sandbox.md) for the tested workflow
and [status measurements](fast-status.md) for the performance comparison.

```sh
git inn book "Implement history pagination"
git inn resume
git inn leave
```

A successful booking prints the checkout and its absolute path. Work in
that directory on a task branch. `resume` verifies ownership, records a
heartbeat and reports the path, branch and state. After saving the work,
`leave` returns the room. If synchronization fails, keep the reservation,
resolve the cause, confirm that the previous operation has stopped and run
`git inn retry`.

## Parallel work

Each row maps a work item to its issue. **Needs** lists the dependencies
for final integration. The integrated build uses the `src/` layout, shares
the session model with the proofs and migrates older pools to schema 5.

| Issue | Work item | Priority | Needs |
| --- | --- | --- | --- |
| [#2](https://github.com/bazer/the-git-inn/issues/2) | 7A — Move the Bend application into `src/` | High | Ready to start |
| [#3](https://github.com/bazer/the-git-inn/issues/3) | 7B.1 — Persist private session bindings across independent processes | Very high | Ready to start |
| [#4](https://github.com/bazer/the-git-inn/issues/4) | 7B.2 — Book one room per session with an idempotent `book` command | Very high | [#3](https://github.com/bazer/the-git-inn/issues/3) |
| [#5](https://github.com/bazer/the-git-inn/issues/5) | 7B.3 — Resume the current room and refresh its heartbeat | Very high | [#3](https://github.com/bazer/the-git-inn/issues/3) |
| [#6](https://github.com/bazer/the-git-inn/issues/6) | 7B.4 — Return the current room with `leave` | Very high | [#3](https://github.com/bazer/the-git-inn/issues/3) |
| [#7](https://github.com/bazer/the-git-inn/issues/7) | 7B.5 — Retry the recorded operation for an interrupted session | Very high | [#3](https://github.com/bazer/the-git-inn/issues/3) |
| [#8](https://github.com/bazer/the-git-inn/issues/8) | 7B.6 — Prove session idempotence, recovery and ownership in BendTT | Very high | Ready to start |
| [#9](https://github.com/bazer/the-git-inn/issues/9) | 7C.1 — Verify the complete booking workflow in a restricted sandbox | Very high | [#4](https://github.com/bazer/the-git-inn/issues/4), [#5](https://github.com/bazer/the-git-inn/issues/5), [#6](https://github.com/bazer/the-git-inn/issues/6), [#7](https://github.com/bazer/the-git-inn/issues/7) |
| [#10](https://github.com/bazer/the-git-inn/issues/10) | 7C.2 — Diagnose sandbox access with `doctor --sandbox` | Very high | Ready to start |
| [#11](https://github.com/bazer/the-git-inn/issues/11) | 7D — Support `both`, `on-claim` and `none` synchronization policies | High | Ready to start |
| [#12](https://github.com/bazer/the-git-inn/issues/12) | 7E.1 — Create a pool and independent clones with `setup` | High | [#11](https://github.com/bazer/the-git-inn/issues/11) |
| [#13](https://github.com/bazer/the-git-inn/issues/13) | 7E.2 — Generate concise project instructions with `git inn instructions` | High | [#4](https://github.com/bazer/the-git-inn/issues/4), [#5](https://github.com/bazer/the-git-inn/issues/5), [#6](https://github.com/bazer/the-git-inn/issues/6), [#7](https://github.com/bazer/the-git-inn/issues/7) |
| [#21](https://github.com/bazer/the-git-inn/issues/21) | 7E.3 — Expand an existing pool to a target room count with `git inn expand` | High | [#12](https://github.com/bazer/the-git-inn/issues/12) |
| [#14](https://github.com/bazer/the-git-inn/issues/14) | 7F — Explain blocked operations and give a safe next command | High | Ready to start |
| [#15](https://github.com/bazer/the-git-inn/issues/15) | 7G.1 — Report the release, commit, schema and Bend versions | High | Ready to start |
| [#16](https://github.com/bazer/the-git-inn/issues/16) | 7G.2 — Run the model, proofs and integration suites on GitHub Actions | High | Ready to start |
| [#17](https://github.com/bazer/the-git-inn/issues/17) | 7G.3 — Publish verified Linux binaries through GitHub Releases | High | [#15](https://github.com/bazer/the-git-inn/issues/15), [#16](https://github.com/bazer/the-git-inn/issues/16) |
| [#18](https://github.com/bazer/the-git-inn/issues/18) | 7H.1 — Add a lightweight SQLite-only `status --fast` view | Medium | Ready to start |
| [#19](https://github.com/bazer/the-git-inn/issues/19) | 7H.2 — Expose the active checkout to integrations with `room --json` | Medium | [#3](https://github.com/bazer/the-git-inn/issues/3) |

## 7A — Source layout

Move the application into `src/` in a behavior-preserving PR.

```text
src/
  main.bend
  application/
  cli/
  domain/
  git/
  storage/
  terminal/
proofs/
tests/
docs/
```

Keep the launcher and Makefile at the root. Update imports, documentation,
mutation fixtures, build dependencies and installation tests. Verify that
touching a nested runtime file triggers a rebuild and that the source
launcher and installed CLI still work outside the project directory.

## 7B — Sessions and reservations

- Discover the pool and repository when unambiguous. Keep explicit
  selection for multiple repositories and conflicting environments.
  Use a stable session identity such as `CODEX_THREAD_ID` and provide an
  explicit alternative for clients without it.
- Store the binding privately under the pool data directory. Validate the
  pool, session, repository, checkout, reservation ID, owner and token.
  A session name alone cannot authorize release. Keep credentials out of
  the new commands' arguments, results, errors and logs.
- Bind a session to at most one active booking in a pool. Repeating
  `book` for the same task must return the same room even after a lost
  response. A different task or repository must leave the booking intact
  and explain the conflict. Concurrent calls must not reserve two rooms.
- `resume` refreshes an existing claim. `leave` clears the binding only
  after a successful return. `retry` infers the saved claim or release
  operation and targets that same reservation. A blocked or interrupted
  operation remains recoverable. A delayed command must never affect a
  room that has since been assigned to a different session.
- Keep `claim`, `heartbeat`, `release` and `recover` available for scripts.
  Preserve their JSON responses and exit codes.

Extend the pure Bend model and BendTT proofs to cover repeat booking,
preservation of a saved reservation across interruption and rejection of
cross-session releases. Verify actual process death, locking, concurrent
requests and database commits separately in integration tests.

## 7C — Sandbox support

Support direct invocations of the installed binary with a stable command
prefix. Each line must work as a separate process with the same session
identity, including when the path contains spaces.

```sh
git-inn book "Implement history pagination"
git-inn status
git-inn resume
git-inn leave
```

A blocked operation uses `git-inn retry`. The caller should need no shell
wrapper, command substitution, `jq`, token export or interactive prompt.
Keep the executable focused on room operations. Do not expose a general
command runner.

Document the filesystem, Git and network permissions required by each
operation. Allowing an executable does not grant those resources.
`git inn doctor --sandbox` should report discovery, database and marker
access, session identity, Git availability and local Git operations.
Distinguish a denied capability from an untested one. Require explicit
opt-in for a bounded remote probe. Diagnosis must preserve refs, schema
and reservations.

## 7D — Synchronization

| Policy | On claim | On release |
| --- | --- | --- |
| `both` | Fetch and fast-forward | Fetch and fast-forward |
| `on-claim` | Fetch and fast-forward | Local checks and return to base |
| `none` | Local checks | Local checks and return to base |

Recommend `on-claim` for new agent pools. Preserve the behavior of existing
`ff-only` and `none` configurations, including active reservations and
recovery. An offline return under `on-claim` must protect local work. The
next claim must synchronize before declaring the room ready. No policy
may silently weaken its checks when the network is unavailable.

## 7E — Setup, expansion and agent instructions

```sh
git inn setup https://github.com/bazer/the-git-inn.git --rooms 3
git inn expand --rooms 6
git inn instructions
```

Create a pool, clone independent rooms, register them and check their
health. Report the resulting paths and settings. A retry after partial
setup must preserve existing files, branches, reservations and bindings.

`expand` takes the desired total for the selected repository, including
occupied rooms. Growing from three rooms to six adds three independent
clones using the existing remote, base branch and sync policy. Register and
verify each addition. Repeating the target adds nothing. A smaller target
never deletes rooms. Concurrent or interrupted runs must preserve existing
work and completed additions without exceeding the target.

Print concise, project-specific English Markdown to stdout. Cover booking,
the returned path, heartbeat, task branches, return, recovery and respect
for other sessions. Update [the example](../../../AGENTS.example.md), the quick
start and the guide. Never overwrite local instructions automatically.

## 7F — Recovery messages

Identify the checkout, the cause, whether the reservation remains active
and the next safe action. For a blocked release, show relevant changed
files and explain how to save work before retrying. Distinguish an operation
that is still running from one ready to retry. Preserve diagnostic codes,
output streams and exit statuses. Sanitize terminal text and keep raw Git
diagnostics and credentials private.

## 7G — Builds and releases

1. Report release version, build commit, supported schema and Bend version.
   Keep a stable short version for scripts. Installed binaries must report
   their build identity even when run inside a different repository.
2. Run model tests, BendTT verification, mutation checks, compilation, both
   integration suites and staged installation on Linux in GitHub Actions
   for pull requests and updates to `main`. Keep the .NET reference optional.
3. Produce verified Linux binaries, checksums and installation instructions
   for GitHub Releases. Match the tag to the build. Test the packaged
   executable outside the source tree. Separate publication from PR checks
   and require a deliberate release action.

## 7H — Status and integrations

The [Stage 6 measurements](../stage-6/verification.md#measurements) recorded 2,105
child processes for full status with 100 clones. Add `git inn status --fast`
to read reservations from SQLite without inspecting each clone. Mark Git
readiness as unchecked. Retain the full checks for booking and diagnosis.
Measure latency, peak memory and subprocesses on 10, 50 and 100 clones.

Expose the current session's checkout to tools that open a pool directory
containing multiple repositories. A `git inn room --json` response
looks like this.

```json
{
  "checkout": "repo-0",
  "path": "/work/the-git-inn/repo-0",
  "repository": "bazer/the-git-inn",
  "branch": "stage-7",
  "base": "main",
  "state": "claimed"
}
```

Define the fallback for local repositories and the result when no unique
binding exists. This lookup must be read-only and omit private credentials.
Consumers such as T3 can use the path to select a repository. Changes to
those consumers are outside this plan.

## Completion checks

- Keep application logic in Bend and the model independent of Git and SQLite.
  Preserve checkout locks across Git operations, keep network calls outside
  pool write transactions and commit lease changes with their history events.
  A stale heartbeat never transfers ownership.
- For each item, add regression coverage, review the change, fix findings
  and repeat the relevant checks. Use disposable pools, separate clones,
  local test remotes and synthetic credentials.
- Run `make test verify demo mutation`, `make integration-native` and
  `make integration`. Retain the 27 core laws and the Stage 6 regression
  cases. Check schema upgrades and failed import rollback with active leases.
- Trial the installed binary in a restricted environment with two sessions,
  separate shells, a lost response, an offline return and a blocked retry.
  Verify that both work branches survive and that the seven-line guide
  suffices. Record the tested commit, permissions, results and remaining limits.

## Previous work

[Stage 6 checklist](../stage-6/plan.md) · [Verification and benchmarks](../stage-6/verification.md)
