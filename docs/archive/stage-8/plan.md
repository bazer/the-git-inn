# The Git Inn — Stage 8 plan

> Archived for [Stage 8](https://github.com/bazer/the-git-inn/tree/8df8a676449ebfc74f33255eef6abe6c70a87837). See the [current guides](../../README.md) for usage.

Make existing pools easier to operate and prepare the first verified Linux
release. Start by letting a team with six working clones return rooms
offline without rebuilding the pool.

## Work items

Each row links to an issue with acceptance criteria. The
[user guide](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md) describes the 0.6.0 candidate. See the
[two-worker pilot](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/pilot.md), [T3 example](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/t3.md) and
[CI measurements](../stage-9/ci.md) for verification details. Publication
requires separate approval of the release commit.

| Issue | Deliverable | When to start |
| --- | --- | --- |
| [#34](https://github.com/bazer/the-git-inn/issues/34) | 8A — Change synchronization policy in place | First priority |
| [#35](https://github.com/bazer/the-git-inn/issues/35) | 8B — Select the booked clone in T3 Code | In parallel with 8A |
| [#36](https://github.com/bazer/the-git-inn/issues/36) | 8C — Make session output easier to read | In parallel with 8A |
| [#37](https://github.com/bazer/the-git-inn/issues/37) | 8D — Reduce Linux CI time and memory use | Measure the Stage 7 baseline first |
| [#38](https://github.com/bazer/the-git-inn/issues/38) | 8E — Preview pool maintenance and cleanup | In parallel with 8A |
| [#39](https://github.com/bazer/the-git-inn/issues/39) | 8F — Verify and publish the first Linux release | Start the pilot early. Publish after 8A–8E and review. |

## Pilot on another project

Before finalizing the designs, try the [Stage 7 workflow](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#session-commands)
on a second real project in a separate pool of independent clones. Use
two workers with distinct sessions. Repeat a booking after a lost response,
resume in a new shell and verify the selected checkout from the pool root.
Block a return with an unsaved file, save it on a branch and retry offline
under `on-claim`. Verify both branches and the final pool state.

Record the build, environment, timings, confusing steps and reproducible
failures in #39. Omit private names, paths, URLs and credentials. Adjust
the relevant issues from this evidence. Repeat the trial with the release
candidate before publishing.

## 8A — Change the synchronization policy in place

An existing `ff-only` repository fetches on both booking and return.
Use [the policy command](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#fast-forward-synchronization)
to switch an existing repository to offline returns.

```sh
git inn repo set-sync backend on-claim --dry-run
git inn repo set-sync backend on-claim
```

- Show the current and proposed policy. Keep repeated requests harmless
  and preserve the existing defaults and the `ff-only` alias for `both`.
- Check the registered remote, base and upstream before enabling sync.
  Refuse changes while a room in the selected repository has an active,
  blocked or interrupted reservation. A concurrent operation must never
  start under one policy and finish under another.
- Preserve paths, markers, credentials, history and local work. Test races
  with booking and expansion, failed validation and switching back to
  `both`. Under `on-claim`, an offline return must succeed after local
  checks. The next booking must still synchronize before work starts.

## 8B — Select the booked clone in T3 Code

Several independent clones can share one remote. Use
[`git inn room --json`](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#finding-the-active-checkout) to
resolve the current session's canonical path and branch. Verify the target
again before an operation that changes Git or opens a PR.

1. Reproduce the problem with two sessions on different branches of the
   same repository. Check local Git commands, T3's repository picker and
   the built-in PR tools separately.
2. Start with agent instructions and a working example. Evaluate a
   [project action](https://github.com/pingdotgg/t3code/blob/main/docs/user/t3-json.md)
   or a [project-scoped MCP tool](https://github.com/pingdotgg/t3code/blob/main/docs/user/tools.md)
   if it simplifies lookup. Verify how the calling session is identified.
   Never assume a shared server inherits the correct thread identity.
3. Document exactly which operations can target a path. An agent finding a
   room does not establish that T3's PR tools use it. Where a built-in tool
   cannot select the room, show the [manual repository choice](https://github.com/pingdotgg/t3code/blob/main/docs/user/multi-repo-projects.md#review-commit-and-open-pull-requests)
   and describe the smallest upstream change needed for automation.

Keep lookup read-only. Missing, stale, ambiguous, blocked or mismatched
bindings must yield no target. Avoid changing the project root for other
threads. T3's [custom worktree layout](https://github.com/pingdotgg/t3code/blob/main/docs/user/multi-repo-projects.md#custom-worktree-layout)
requires linked worktrees, which cannot replace the inn's independent clones.

## 8C — Make session output easier to read

Show the room and absolute path after `book`, the branch and state after
`resume`, and the room and `free` after `leave`. Make it clear which
operation `retry` completed. Keep actionable recovery guidance on stderr.

Preserve redirected output, explicit `--json`, exit codes, low-level commands
and the 8B lookup contract. Test both launchers in a terminal and through
pipes, including narrow windows, spaces, Unicode, detached HEAD and errors.
Keep the [agent example](../../../AGENTS.example.md) accurate and free of secrets.

## 8D — Reduce Linux CI time and memory use

The [Linux workflow](../../../.github/workflows/ci.yml) runs eight native claims
together and batches hosted source claims in pairs. A Stage 7 runner shut
down during the eight-process source test. One local source invocation
peaked near 2.4 GiB. The runner's shutdown cause was never confirmed.

Measure elapsed time, peak memory and runner minutes for setup, proofs,
native and source tests. Compare bounded concurrency, independent test
groups and reuse of verified tools on comparable runners. Record the
trade-offs and before-and-after results with links to the runs.

Keep real source invocations, all existing suites, native contention,
mutation tests, staged installation and package checks. Show that newly
registered suites run and failures propagate. Keep PR jobs read-only and
[release publication](../../../.github/workflows/release.yml) separate.

## 8E — Preview pool maintenance and cleanup

Provide a local, read-only report for stale sessions, interrupted operations,
old lock files and branches already merged into the verified base. Include
the comparison ref, evidence, uncertainty and next steps. Offer JSON and
a repository filter.

A stale heartbeat never transfers ownership. Persistent lock files prevent
different processes from locking different files under the same name.
Age alone cannot establish that they are safe to remove. Protect active
rooms, unpublished work, checked-out branches and uncertain results.

Test that a preview leaves the pool, Git refs and working trees unchanged.
Any cleanup action needs explicit selection and a fresh check under the
appropriate lock. If the branch or reservation changed, stop. Keep cases
without a safe procedure advisory.

## 8F — Verify and publish the first Linux release

Use the [release checklist](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/releases.md) and existing manual workflow.
The approved candidate [version](../../../VERSION) is `0.6.0`. Record
compatibility, dependencies, backup and restore
steps, including the schema 4 to 5 upgrade and older client limitations.

- Resolve pilot blockers and review the combined 8A–8E changes. Run all
  Linux checks and rehearse `make check-package` on a clean candidate.
- After release approval, tag the exact reviewed commit and explicitly
  dispatch the release workflow. Ordinary pushes and PRs cannot publish.
- Download the published Linux x86-64 binary and checksums. Verify the
  digest and build identity, then book, resume and return a room outside
  the source tree. Record the release URL and results in #39.

## Verification for each change

Keep application logic in Bend and proofs independent of SQLite and Git.
Use disposable pools and local remotes for regression tests. Keep network
calls outside pool write transactions. Review each change, fix findings
and repeat the relevant checks. Before release, run the full suite including
the [isolated sandbox trial](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/sandbox.md).

```sh
make test verify demo mutation
make integration-native
make integration
make check-version check-package
make sandbox
```

## Previous work

[Stage 7 plan](../stage-7/plan.md) · [Sandbox results](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/sandbox.md#trial-results) ·
[Status measurements](../stage-7/fast-status.md) · [Stage 6 plan](../stage-6/plan.md)
