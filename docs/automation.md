# Automate a booking

Use a distinct, stable session for each worker. The client checks
`--session NAME`, then `CODEX_THREAD_ID`, then `GIT_INN_SESSION`.
Names and tasks are visible in the pool. Let Git Inn manage credentials.

Start in the pool directory. Outside it, select a pool with `--pool PATH`
or set `REPO_POOL` for the process. See [pool discovery](pools.md#pool-discovery).
When booking from a pool with multiple repositories, pass `--repo NAME`
to `book` alone. See [agent instructions](agents.md) for a project template.

## Run a command in the booked room

This shell example uses jq and an existing pool with one repository.
Choose a unique worker name and keep it for the whole task.

```sh
(
set -eu
worker=report-1
git inn book "Inspect changes" --session "$worker" --json >/dev/null
dir=$(git inn room --session "$worker" --path)
git -C "$dir" status --short --branch
result=$(git inn leave --session "$worker" --json)
printf '%s\n' "$result" | jq -e '.status == "free"'
)
```

If a command fails, inspect the booking with the same session. A lost
reply to `book` is safe to retry with the same task and session. A blocked
operation needs [recovery](troubleshooting.md). Avoid returning a room
unconditionally on exit. Work may still be in progress.

## Change directories

An executable cannot change its parent shell's directory. In Bash you can
source `completions/inn-cd.bash` from a trusted checkout and run `inn-cd`
in the pool. In a script with an active session, use the following.

```sh
dir=$(git inn room --path) && cd -- "$dir"
```

The first command saves the verified path in `dir`. The shell runs `cd`
only if lookup succeeds. Quotes preserve spaces and `--` ends option parsing.
A failed lookup leaves stdout empty. Never reuse an earlier path on failure.
A successful lookup is a snapshot and does not refresh the booking.

## Read results

Use `--json` for predictable output. Redirecting stdout also selects JSON
for bookings and views. `instructions` prints Markdown. Errors go to stderr.
In JSON mode, check `error.code` and `error.message`. A health report from
`doctor --json` goes to stdout even when the pool is unhealthy.

```sh
git inn room --json
```

```json
{
  "checkout": "repo-0",
  "path": "/work/team pool/repo-0",
  "repository": "bazer/the-git-inn",
  "branch": "fix-login",
  "base": "main",
  "state": "claimed"
}
```

`branch` is null for a detached HEAD. For standard GitHub remotes,
`repository` is the owner and repository name. Local paths, unrecognized
addresses and URLs with credentials use the pool's repository name.
The result omits the remote URL and reservation credentials.

`room --path` writes one absolute path followed by a newline. It rejects
terminal controls, Unicode line or paragraph separators and bidirectional
formatting controls. For those names use `room --json` and pass the decoded
path directly to the child process. Shell substitution strips trailing
newlines. Choose either `--path` or `--json`.

| Exit | Meaning |
| --- | --- |
| 0 | Success |
| 1 | Other failure |
| 2 | Arguments or configuration |
| 3 | Lock or ownership conflict |
| 4 | Git, recovery or health check failure |
| 130 | Interrupted terminal view |

## Remove reviewed local branches

[Review the safety checks](maintenance.md) and stop manual Git activity
first. Use `git inn maintenance --json` to identify a candidate. Keep the
room name, full local ref and full lowercase commit ID from that snapshot.
Set `tip` to the reviewed ID before running the example.

```sh
git inn maintenance remove repo-0 refs/heads/topic "$tip" --dry-run
```

Review the plan. To approve removal of that branch and its reflog, use
the same selection and ID. Never substitute a newly read tip.

```sh
git inn maintenance remove repo-0 refs/heads/topic "$tip" --apply
```

Repeat the three arguments for each additional branch. Supply each room
and ref pair once. Read the JSON arrays `planned`, `removed`, `skipped`
and `failed`. Skips alone exit 0. A failed transaction exits 4 and earlier
removals can persist. Inspect the room again before retrying.

## Try a local demo

The example uses a temporary pool and a local remote. Run the entire
block in one shell. The subshell keeps the demo settings local.

```sh
demo=$(mktemp -d) || exit 1
(
set -e
git init -q -b main "$demo/seed"
git -C "$demo/seed" config user.name Demo
git -C "$demo/seed" config user.email demo@example.invalid
git -C "$demo/seed" commit -q --allow-empty -m "Open the inn"
git clone -q --bare "$demo/seed" "$demo/server.git"
git clone -q "$demo/server.git" "$demo/room-404"

export REPO_POOL="$demo/pool"
git inn --pool "$REPO_POOL" pool register "$demo/room-404" --repo backend
git -C "$demo/seed" commit -q --allow-empty -m "Restock the minibar"
git -C "$demo/seed" push -q "$demo/server.git" main

git inn book "Fix the checkout flow" --session demo
workdir=$(git inn room --session demo --path)
git -C "$workdir" log -1 --oneline
git inn status --table
git inn resume --session demo
git inn leave --session demo
git inn history room-404 --details --include-heartbeats --limit 0
)
```

Booking fast-forwards the clone to the new commit. The client keeps
credentials private. A stale heartbeat never frees a room. The files
remain under `$demo`. To inspect them, run
`git inn --pool "$demo/pool" status --watch`. Press `q` to quit.
