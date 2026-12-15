# Working with The Git Inn
1. Use one stable, unique session per worker across shells. Precedence is `--session NAME`, then `CODEX_THREAD_ID`, then `GIT_INN_SESSION`.
2. Run `git inn --pool 'POOL_ROOT' book "Describe the task" --repo REPO` before editing or building.
3. Work in the returned path on a task branch. Respect other sessions, even when their heartbeats are stale.
   To find your room without refreshing the heartbeat, use
   `dir=$(git inn --pool 'POOL_ROOT' room --path) && cd -- "$dir"`.
   Use `room --json` when you need the exact path, branch or repository.
4. Run `git inn --pool 'POOL_ROOT' resume` in a fresh shell and periodically to refresh the heartbeat.
5. Save your work, check Git status, then run `git inn --pool 'POOL_ROOT' leave` and confirm `free`.
6. If blocked or interrupted, confirm the previous process and its Git commands stopped, fix the cause and run `git inn --pool 'POOL_ROOT' retry`.
