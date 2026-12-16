# Review and remove merged local branches

Start with a read-only report. Use the [current client](installation.md)
in a trusted pool. The examples use a repository named `backend`. Omit
the filter to inspect every repository.

## Preview maintenance

```sh
git inn maintenance
git inn maintenance --repo backend --json
```

The preview runs locally without fetching, upgrading the schema, claiming
rooms or performing cleanup. Redirection selects JSON. JSON has
a `rooms` array ordered by checkout and a pool-wide `locks` summary. The
repository filter applies to rooms. Lock names cannot reliably identify
a repository. Counts include persistent session files and the subset last
modified at least 60 minutes ago. A null count means inspection failed.
Never unlink these files, even if a lock appears idle. Another process can
still hold the original inode.

Each room shows its state, operation, last update in UTC, stale flag and
suggested next step. A heartbeat older than 60 minutes warrants contacting
the owner. It proves neither abandonment nor permission to reuse a room.
Reserved rooms skip branch inspection, including blocked operations and
claims or returns that may still have a running Git process. Confirm the owner
and check that all previous processes have stopped before following
[recovery](troubleshooting.md). Preserve unsaved files and unpublished commits.

For a clean, available room with verified tracking, `git.comparison_ref`
and `git.base_tip` identify the **local base** used for reachability.
`upstream` and `upstream_tip` identify the last local tracking snapshot.
The server may have moved. Each branch includes its full ref, tip, reason
and a boolean `candidate`. Only a fully merged tip outside the base and
checked-out branches qualifies for review. A changed remote, unpublished
base commits, local-only sync, incomplete history or uncertain checks leave
the comparison null and the branch list empty. Inspect `git.reason`.

The preview also withholds candidates if it detects pending ref updates,
a change of current branch, ambiguous names or terminal controls. It skips
rooms with filters, filesystem monitors, submodules or other helper settings
that could run external commands during inspection. These cases can appear
as `unavailable_or_changed`. Use trusted clones and configuration, and avoid
changing Git settings during the preview.

Repeat the preview after `pool_changed` (exit 3). Even a successful preview
can go stale immediately. Schema 1 lacks tracking metadata and is rejected
without migration.

## Remove reviewed local branches

Coordinate with the owners and stop manual Git commands, background editor
updates and other users of these clones before proceeding. Check the
reservations, refs and upstream independently. Save any work you need, including unpublished
commits. A merged tip does not tell you whether someone still needs the
branch name or its reflog.

In a terminal, choose either method.

- **By number.** Run `git inn maintenance remove`. At the fresh list, type
  one number or several separated by spaces, such as `1 3`. Numbers belong
  only to that prompt. Press Enter with an empty selection to cancel.
- **By name.** Run `git inn maintenance remove repo-0 topic`, replacing
  both names with the room and local branch you reviewed.

Check every room, branch and full commit ID in the confirmation. Press
Enter to cancel or type `y` and press Enter to remove the listed branches
and their reflogs. Remote branches and local branch configuration remain.
No locks are held while you decide. A new booking or changed tip prevents
removal of that item.

Read every result. Items run independently, so earlier removals survive
a later failure. After interruption or timeout, confirm the CLI and Git
have stopped, then inspect the refs and preview again. Git may have
committed a removal before the reply arrived. Keep all locks in place.
For pipes or JSON, see [scripted removal](automation.md#remove-reviewed-local-branches).

## What the checks cover

The client takes the checkout gate, checks the marker and reservations,
and repeats the local preview checks for each item. Linked worktrees and
symbolic aliases to the selected ref, including root refs such as
`ORIG_HEAD`, prevent removal. The files backend and GNU `find` are required.
No fetch occurs.

Removal also requires GNU `timeout` and `cat`, Bash with `pipefail`,
util-linux `setpriv --pdeathsig` and `flock`, and Git with interactive
`update-ref --stdin` transactions. Bend drives the transaction over pipes.
The supervisor sends TERM after 15 seconds and KILL one second later if
needed. Git verifies HEAD, the local base, the tracking tip and the
selected tip.
While Git holds the prepared transaction locks, the CLI checks that HEAD
still points directly to the expected branch and all participating branch
and tracking refs are direct. A mismatch aborts the transaction. Git removes
only the selected local ref and its reflog. Branch configuration remains.
Reference transaction hooks are disabled for this operation. Use trusted
clones where this is appropriate.

Manual Git operations and editor background updates bypass the gate.
Git cannot atomically verify the worktree contents,
configuration, linked worktree list or pool marker alongside the ref update.
Other refs can become aliases after inspection. A ref changed and restored
to the same value before Git takes its locks can escape detection. A dry
run reserves nothing after it returns.
