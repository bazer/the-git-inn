# The Git Inn — Stage 10 plan

> Archived for [Stage 10](https://github.com/bazer/the-git-inn/tree/e781cd514b4173b5385721e49a9aeda64e7b2c79). See the [current guides](../../README.md) for usage.

Make it easier to return rooms, find the right clone and maintain a busy
pool. Start with two problems that showed up during parallel work.
Merged branches accumulate across independent clones, and a short-lived
Git lock can leave a clean room blocked until its owner retries.

## Work items

The six implementation branches started from the same commit, one per
clone. The integration branch combines them, updates the shell vocabulary
and prepares the [0.7.0 notes](../../releases/v0.7.0.md). The published
[0.6.0 release](../../releases/v0.6.0.md) is the compatibility baseline.

| Issue | Review | Decision |
| --- | --- | --- |
| [#62](https://github.com/bazer/the-git-inn/issues/62) | [10A](https://github.com/bazer/the-git-inn/pull/75) | [Remove reviewed branches](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#remove-reviewed-local-branches) with an exact tip and an explicit dry run or application. |
| [#63](https://github.com/bazer/the-git-inn/issues/63) | [10B](https://github.com/bazer/the-git-inn/pull/74) | Allow one 500 ms polling budget per return. Retain the original checkout identity across lock waits. |
| [#64](https://github.com/bazer/the-git-inn/issues/64) | [10C](https://github.com/bazer/the-git-inn/pull/71) | Print one verified path with `room --path`. Keep JSON for exact paths containing display controls. |
| [#65](https://github.com/bazer/the-git-inn/issues/65) | [10D](https://github.com/bazer/the-git-inn/pull/72) | Verify a private worker's checkout and revision. Keep [manual T3 selection](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/t3.md) until the host can route a specific worker. |
| [#66](https://github.com/bazer/the-git-inn/issues/66) | [10E](https://github.com/bazer/the-git-inn/pull/73) | Offer [offline completions](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#shell-completions) for Bash, Zsh and Fish. Keep the existing parser. |
| [#67](https://github.com/bazer/the-git-inn/issues/67) | [10F](https://github.com/bazer/the-git-inn/pull/70) | Use the [mise GitHub backend](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/releases.md#install-with-mise) and retain manual installation. |
| [#68](https://github.com/bazer/the-git-inn/issues/68) | 10G | Verify the combined candidate. Approval of the exact tag and commit precedes publication and the two-version mise trial. |

## 10A — Remove reviewed local branches

Keep the [maintenance preview](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#maintenance-preview) read-only.
Let an operator select exact checkout, ref and tip combinations for removal.
Before applying a selection, acquire the checkout gate and recheck the
binding, reservation, worktree, base and tracking refs. Verify that each
selected tip is still fully merged and guard deletion against a moved ref.

Skip reserved rooms, uncertain results, base branches and branches checked
out in any worktree. Preserve remote refs, files and locks. Report what
changed and why a branch was skipped. Exercise concurrent bookings, branch
switches, interrupted cleanup and repeated requests in disposable clones.

## 10B — Recheck short-lived locks on return

Give `leave` and `release` a small, measured wait budget when a transient
Git lock is the only obstacle. Wait outside the pool write transaction.
Revalidate ownership, binding and [Git readiness](../../../src/git/local.bend) before
proceeding. Never remove locks or replay a Git mutation.

Test a lock that disappears, one that persists, an unfinished merge or
rebase, a dirty checkout and an interrupted wait. Preserve the reservation
and [explicit recovery](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#recovery) on failure. Measure the
uncontended path and show that another room can still make progress.

## 10C — Print the active checkout path

Add `git inn room --path` for callers that only need the directory. A shell
could then use `dir=$(git inn room --path) && cd -- "$dir"`. Print one
verified absolute path on success. Leave stdout empty on error and reject
paths that cannot be represented on one line. Keep `--json` available for
exact paths and structured metadata. Reject conflicting output options.

Reuse the [read-only lookup](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#finding-the-active-checkout).
Cover spaces, Unicode, two sessions on the same upstream, stale bindings
and blocked returns. Update help and the [agent example](../../../AGENTS.example.md).

## 10D — Connect T3 workers to their booked clones

Use the [MCP prototype](../stage-9/mcp.md) to test a private launcher
that binds each worker to its own pool, repository and session. Start
read-only. Reject missing or ambiguous identity and keep mutations opt-in.
Use `room --json` and recheck the checkout, branch and revision before
handing a target to the host.

Test two workers, lost replies, reconnects and changed targets. Record
which steps T3 can perform and which were simulated. If T3 cannot bind a
worker or route a PR action to a specific clone, keep the tested
[manual selection procedure](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/t3.md) and describe the missing host
support. Leave live editor settings unchanged.

## 10E — Ship shell completions

Extend the [CLI experiment](../stage-9/cli.md) to complete commands,
flags and fixed values for `git inn` and `git-inn` in Bash, Zsh and Fish.
Preserve Git's other completions and the production parser. Document
opt-in installation and removal without editing shell profiles automatically.

Exercise completion in each shell outside a repository. Verify that it
works without opening a pool, contacting a remote or exposing session
data. Check suggestions against the integrated CLI, including new flags,
mutually exclusive options and quoted paths.

## 10F — Support installation and upgrades through mise

Use the [mise GitHub backend](https://mise.jdx.dev/dev-tools/backends/github.html)
to install the published Linux x86-64 binary as `git-inn`. Keep version
management in mise. Document installation, checking for updates, upgrading
and selecting a previous release. Keep the [manual installation](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/releases.md#install-or-upgrade)
and `make install` from `main` available. Explain how to check which
executable Git finds when both are installed.

Start with `mise use -g 'github:bazer/the-git-inn[bin=git-inn]@0.6.0'` in
an isolated home. Verify the digest against `SHA256SUMS` and the revision
against the release tag. Explain how mise's minimum release age affects
automatic version selection. Check whether `git-inn` qualifies for a
[registry shorthand](https://mise.jdx.dev/contributing/registry.html).
Keep the direct GitHub command usable independently of registration.

## 10G — Prepare version 0.7.0

Review the changes since 0.6.0, including [Stage 9](../stage-9/plan.md).
In the release PR, update [VERSION](../../../VERSION) and write notes that distinguish
shipped features from experiments. Preserve a manual upgrade path for
0.6.0 users. Rehearse upgrades with an active session, history preservation,
binary rollback and a [cold restore](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/releases.md#back-up-and-restore-a-pool).

Run the full checks below on the integrated candidate. Repeat the
[two-worker pilot](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/pilot.md) with the packaged Linux x86-64 binary.
Record the commit, checksums and test results in the release issue.
Obtain explicit approval for the exact tag and commit before tagging or
publishing. Follow the [release checklist](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/releases.md#prepare-a-release)
and verify a fresh download after publication. In an isolated mise home,
upgrade from 0.6.0 to 0.7.0 and switch back. Verify the selected binary
and revision at each step. Test pool restoration separately from binary
selection.

## Verification for each change

Keep application logic in Bend and proofs independent of Git and SQLite.
Use disposable pools, local remotes and temporary installation prefixes.
Add regression tests for changed behavior on both launchers. Review each
change, fix findings and repeat the relevant checks. Record the tested
revision and results in its issue or PR.

Keep [Linux CI](../stage-9/ci.md) coverage and the target of at most one minute
per regular job, preferably under 30 seconds. Before release, run the full
suite including the [isolated sandbox trial](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/sandbox.md).

```sh
make test verify demo mutation property-mutation
make integration-native
make integration
make check-cli-probe check-mcp
make check-version check-package
make sandbox
```

## Previous work

[Stage 9 plan](../stage-9/plan.md) · [Stage 8 plan](../stage-8/plan.md) ·
[Stage 7 plan](../stage-7/plan.md) · [Stage 6 plan](../stage-6/plan.md)
