# Two-worker pilot

Run this optional trial from the source checkout after `make check-package`.
Use a trusted local copy of a small public project with the base branch
present under `refs/heads`. The example's first clone is the only network
step. Skip it if you already have a copy.

```sh
sample=$(mktemp -d)
git clone --bare https://github.com/octocat/Hello-World.git "$sample/public.git"
git -C "$sample/public.git" rev-parse refs/heads/master
tag="v$(cat VERSION)"
python3 tests/pilot.py "$sample/public.git" master \
  --cli "bin/$tag/git-inn-$tag-linux-x86_64"
```

The [Python 3 harness](../tests/pilot.py) defaults to `bin/git-inn`. It
makes a separate bare copy via Git's file transport and creates a temporary
pool with two independent clones. It uses a temporary home, explicit sessions
and fresh shells. It runs no project code and pushes nothing. The names
`pilot-one`, `pilot-two` and `pilot-note.txt` must be available. The harness
removes its own temporary directory. The input copy under `$sample` remains
yours to remove. Ordinary suites need no public checkout.

## What to verify

The harness prints the build identity and timings. It checks command help
and creates two rooms with the default `on-book` policy. Each command runs
in a new shell without inherited pool or session variables.

1. Both workers book concurrently. One discards the reply and repeats the
   same request. Its booking ID must match the one in `status`.
2. Each worker checks `room` before editing, creates a branch and runs
   `resume` and `room` again. The paths must differ. Each must match the
   worker's booking, branch and entry in `status`.
3. One worker tries to return a room with staged work. The CLI must report
   `release_blocked` and retain the booking. Both workers commit their work.
4. With the mirror offline, the blocked worker runs `retry` and the other
   runs `leave`. Both rooms must be free on the original base commit. Each
   task branch must still point to its saved commit and contain its note.
   The output of `pool --json` must stay unchanged throughout.

Record the full build revision, package SHA-256, source revision, timings,
failures and any unclear steps in the release report. See the
[release checklist](releases.md#prepare-a-release) and
[Stage 8 results](archive/stage-8/pilot.md).
