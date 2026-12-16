# Working with The Git Inn
1. Use one stable, unique session per worker across shells. Precedence is `--session NAME`, then `CODEX_THREAD_ID`, then `GIT_INN_SESSION`.
2. Book a room before editing or building. Run `git inn --pool 'POOL_ROOT' book "Describe the task" --repo REPO` and confirm `claimed`.
3. Verify your booking with `git inn --pool 'POOL_ROOT' room`. Work on a task branch in the directory it prints. A stale booking remains occupied.
4. Run `git inn --pool 'POOL_ROOT' resume` in a fresh shell and periodically to refresh the heartbeat.
5. To return a room, save your work, check Git status, run `git inn --pool 'POOL_ROOT' leave` and confirm `free`.
6. If booking or return is blocked or interrupted, confirm the previous command and its Git processes have stopped. Fix the cause and run `git inn --pool 'POOL_ROOT' retry` with the same session.
