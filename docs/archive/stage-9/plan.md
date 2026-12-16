# The Git Inn — Stage 9 plan

> Archived for [Stage 9](https://github.com/bazer/the-git-inn/tree/2475ea2214f0f674fb14dd01ba547b470a4f319c). See the [current guides](../../README.md) for usage.

Use Bend libraries to test more reservation histories, simplify the CLI and
reduce the work needed to inspect a pool. Keep the [0.6.0 release](../../releases/v0.6.0.md)
as the compatibility baseline for both launchers, schema 5 and existing pools.

## Work items and results

| Issue | Review | Decision and evidence |
| --- | --- | --- |
| [#48](https://github.com/bazer/the-git-inn/issues/48) | [9A](https://github.com/bazer/the-git-inn/pull/55) | Run [192 replayable histories](properties.md) in the proofs job. |
| [#49](https://github.com/bazer/the-git-inn/issues/49) | [9B](https://github.com/bazer/the-git-inn/pull/58) | Validate arguments before migration. Keep [generated help and completions](cli.md) experimental because duplicate options behave differently. |
| [#50](https://github.com/bazer/the-git-inn/issues/50) | [9C](https://github.com/bazer/the-git-inn/pull/56) | [Hash in Bend and reduce filesystem subprocesses](helpers.md) while preserving lock and import identities. |
| [#51](https://github.com/bazer/the-git-inn/issues/51) | [9D](https://github.com/bazer/the-git-inn/pull/60) | [Inspect up to four rooms](inspection.md) in native status and doctor when direct Git probes support parent-death cleanup. |
| [#52](https://github.com/bazer/the-git-inn/issues/52) | [9E](https://github.com/bazer/the-git-inn/pull/59) | Keep the [MCP prototype](mcp.md) separate. Require a trusted per-worker launcher and opt-in writes. |
| [#53](https://github.com/bazer/the-git-inn/issues/53) | [9F](https://github.com/bazer/the-git-inn/pull/57) | [Update process and TTY](dependencies.md), keep one Unicode table version and retain SQLite. |

The six branches share the 0.6.0 runtime baseline. The integration branch
combines their commits and reruns the tests against one client. The
experiments stay outside normal builds, installation and editor settings.

## 9A — Generate reproducible reservation tests

Use [bend-kit-property](https://github.com/paymog/bend-kit/tree/main/property)
to generate sequences for the pure [reservation](../../../src/domain/pool.bend)
and [session](../../../src/domain/session.bend) models. Include duplicate requests,
conflicting owners, interruptions, stale completions and retries. Check
that a repeated booking keeps one room and a failed return retains the
binding until the owner completes the return.

Run bounded, deterministic cases in CI. Print the seed, trial, reduced
sequence and replay command on failure. Demonstrate replay with a deliberate
[mutation](../../../tests/mutation.sh) in a disposable copy. Keep the generator out
of production builds and retain the BendTT proofs and real-process tests.

## 9B — Evaluate generated CLI help and completion

Try the pure parser from [cli](https://github.com/viridale/bend-cli) as a
single source for [argument handling](../../../src/cli/args.bend) and [help](../../../src/main.bend).
Prototype `book`, `repo set-sync` and global options. Test suggestions and
Bash completion for both `git-inn` and `git inn`. Check Zsh and Fish support
and document how Git handles `--help`. Completion must work outside a pool.

Compare both launchers with 0.6.0 for duplicate flags, missing values,
session precedence, secret redaction, exit codes, terminal text and JSON.
Invalid commands must leave the database untouched. Record build time and
binary size, then migrate compatible commands or explain the remaining gaps.

## 9C — Reduce external filesystem and hash commands

Measure child processes, latency and required permissions for setup,
booking, resume, return and [sandbox diagnostics](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/sandbox.md). Try Bend
Base and [bend-kit-files](https://github.com/paymog/bend-kit/tree/main/files)
for routine filesystem probes. Test [hhefesto-sha2](https://hub.bend-lang.com/n/hhefesto-sha2)
against `sha256sum` for [session locks](../../../src/application/sessions.bend),
[remote identities](../../../src/git/remote.bend) and [imports](../../../src/application/legacy.bend).
Check exact bytes, Unicode, block boundaries and large files.

Reopen a 0.6.0 pool to verify lock names, bindings and import history.
Preserve canonical paths, private permissions, stable locks, symlink checks
and exclusive publication during concurrent expansion. Keep helpers where
equivalence is uncertain. Update `doctor --sandbox` and the installation
guide when requirements change. Keep the current batched time conversion
in [zone.bend](../../../src/terminal/zone.bend). The standalone timezone prototype
was slower than GNU `date` for a batch of 256 timestamps.

## 9D — Inspect clones concurrently

Evaluate bounded workers from Bend Base or
[bend-kit-concurrency](https://github.com/paymog/bend-kit/tree/main/concurrency) for
read-only Git probes in [full status and diagnostics](../../../src/application/views.bend).
Preserve row order, filters, redaction and individual failures. Keep database
handles and checkout gates under explicit ownership. Leave `status --fast`
free of per-room Git probes and preserve the existing booking and return rules.

Repeat the [status measurements](../stage-7/fast-status.md) for 10, 50 and 100
clones. Include a small pool, a slow clone, changing refs, concurrent
reservations and interrupted workers. Compare serial and bounded runs for
latency, peak memory, child count and maximum simultaneous probes. Use the
results to select a limit and identify paths that should remain serial.

## 9E — Prototype a session-bound MCP server

Build an opt-in [ezmcp](https://github.com/Emerging-Patterns/ezmcp) prototype
over local stdio. Start with a trusted launcher that binds a worker to one
pool and session. A zero-argument `current_room` must reuse the
[room lookup](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#finding-the-active-checkout) and reject
missing, ambiguous or mismatched context. Callers must never
select another worker's session.

Evaluate scoped `pool_status` and `pool_maintenance`. Enable experimental
`book_room`, `resume_room` and `leave_room` only with verified ownership
and explicit permission. Keep recovery explicit and credentials private.
Test two workers, lost replies, reconnection and blocked returns. Document
the [T3 routing limits](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/t3.md) and manual fallback. Keep normal CLI
startup independent of MCP and leave live editor settings unchanged.

## 9F — Upgrade and verify pinned dependencies

Inventory the [current dependencies](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#requirements), transitive
imports, licenses, content hashes, native effects and runtime requirements.
Review process, TTY, Unicode and SQLite against Bend 2.0.41. Check the TTY
split between pure text functions and OS operations. Pin compatible updates
by hash in separate commits and explain deferrals and rollback steps.

Test fresh downloads and an offline rebuild with a populated cache. Check
terminal width, watch signals, subprocess failures, migration and restore.
Compare build cost, memory, binary size and runtime dependencies. Update
the guide and rerun affected checks after integrating the other work.

## Verification for each change

Keep application logic in Bend and proofs independent of SQLite and Git.
Use disposable pools and local remotes. Keep network calls outside pool
write transactions. Review each change, fix findings and repeat the
relevant checks. Record the tested revision and results in its issue or PR.

Keep [Linux CI](ci.md) coverage and the target of at most one minute
per regular job, preferably under 30 seconds. Before release, run the full
suite including the [isolated sandbox trial](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/sandbox.md). Follow the
[release checklist](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/releases.md#prepare-a-release) for separate approval.

```sh
make test verify demo mutation
make integration-native
make integration
make check-version check-package
make sandbox
```

## Previous work

[Stage 8 plan](../stage-8/plan.md) · [Two-worker pilot](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/pilot.md) ·
[Stage 7 plan](../stage-7/plan.md) · [Stage 6 plan](../stage-6/plan.md)
