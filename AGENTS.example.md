# Working with The Git Inn

Replace `POOL_ROOT` and `REPO` with the project's pool directory and repository
name. Use independent clones dedicated to this pool. Follow the project's
branch, commit and review conventions.

1. Run `git inn --pool POOL_ROOT doctor`. Check the reported root and resolve
   any issues before choosing a checkout.
2. Pick a unique owner ID for the session. Use `--owner`, `REPO_POOL_OWNER` or
   `CODEX_THREAD_ID`. Save the claim response privately.
   ```sh
   claim=$(git inn --pool POOL_ROOT claim auto --repo REPO --owner SESSION --task "Describe the task" --json)
   checkout=$(printf '%s' "$claim" | jq -er .checkout)
   token=$(printf '%s' "$claim" | jq -er .token)
   ```
3. Work in the returned `path`. Keep the checkout name, owner, reservation ID
   and token for the session. Keep the token and raw claim out of chat, logs
   and Git.
4. When resuming work, run
   `git inn --pool POOL_ROOT heartbeat "$checkout" --owner SESSION --token "$token"`.
   A stale reservation still belongs to its owner.
5. Save your work according to the project rules and check Git status. Run
   `git inn --pool POOL_ROOT release "$checkout" --owner SESSION --token "$token"`.
   A successful release returns `free`.
6. If a command fails, inspect `git inn --pool POOL_ROOT status --details`.
   Confirm that the previous process has stopped. Resolve the cause and use
   `recover` with the matching action, owner and token for that reservation.
   Preserve lock files, ownership markers and local changes.
