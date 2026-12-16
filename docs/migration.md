# Migrate from Python Repo Pool

Use this procedure for a version 1 Python `repo-pool.json`. To upgrade an
existing Git Inn database, follow the [installation guide](installation.md).
The .NET client has a different format. Git Inn rejects .NET markers, but
the .NET client may ignore Git Inn markers. **Never let two managers use
the same clones.**

## Preview the move

Choose a destination pool and a repository name. Here the original clones
are direct children of `/work/old` and will stay there. Use a private local
filesystem. The examples assume `main`, `origin` and `on-book`. For a new
repository, specify any other `--base-branch`, `--remote` and
[policy](pools.md#fast-forward-synchronization) on every invocation.

```sh
git inn --pool /work/team pool import /work/old/repo-pool.json --root /work/old --repo backend
```

Preview is the default. You can run it while Python is still in use.
It checks the input, clones, remote and destination without creating or
upgrading a database or writing markers. Review these results privately.

- Compare the room list with the names in `leases`, optional `history`
  and direct `vMaster-*` directories. Avoid symlinks and paths outside
  the root. Missing clones appear as unavailable after import.
- Check the event count, conflicts and outstanding reservations. Use a
  destination repository without bookings or history for the first import.
- Resolve `invalid_import` against the original Python data. Never edit out
  a reservation to bypass `legacy_reservations`. A Python reservation cannot
  prove ownership of a Git Inn session.

## Stop Python and import

1. Finish bookings and recover pending operations with Python. Stop every
   legacy writer, including scheduled jobs. Keep the clones idle.
2. Back up the final JSON byte for byte and preserve the clones, including
   unpublished work. For an existing destination, also
   [back up the stopped pool](installation.md#back-up-and-restore-a-pool).
3. **Repeat the preview above on the final file.** Confirm the room list,
   zero active reservations and expected history count. Record the count
   and the `sha256` by adding `--json` to the preview command.
4. Only then acknowledge that writers have stopped. The flag does not
   stop them for you.

```sh
git inn --pool /work/team pool import /work/old/repo-pool.json \
  --root /work/old --repo backend --legacy-stopped --json
```

The importer checks the input again, initializes the pool as needed and
registers the rooms. It leaves the source file and Git branches intact.
Use only Git Inn for these clones from now on.

## Verify before booking

```sh
git inn --pool /work/team doctor --json
git inn --pool /work/team pool
git inn --pool /work/team status --details --repo backend
git inn --pool /work/team history --details --include-heartbeats --limit 0 --repo backend
```

Compare the cutover digest with the final preview. Check health, paths,
settings and availability. Investigate missing rooms
or other [diagnostics](troubleshooting.md) before use. Compare the full
history with the final preview and source events. The default 30 events
can hide omissions or duplicates. Owners, tasks and timestamps survive,
with times expressed in UTC in JSON. Public IDs are new. Original identifiers,
extra fields and metadata stay private.

## Recover an interrupted import

Keep Python stopped. Confirm all previous processes have exited. Preserve
the pool and every marker. Pool data commits in one transaction, but clone
markers are separate files. Fix the cause and repeat the **same cutover
command** with the same destination, settings and identical file bytes.
Even an extra newline changes the digest.

The importer recognizes a committed import by SHA-256 (`already_imported`
in JSON). If the transaction rolled back, it can reuse matching markers.
Repeat all verification steps. Check that the digest matches and each source
event appears exactly once. If you see `import_exists` or `import_not_empty`,
check the destination and original input before proceeding. Never clear
history or remove markers to force a second import.
