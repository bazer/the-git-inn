# Your first booking

[Install the 0.8.0 client](installation.md) and run `git inn -h`. You should
see `pool` under Administration. If you have the published 0.7.0 binary,
use the [0.7.0 guide](https://github.com/bazer/the-git-inn/blob/v0.7.0/docs/guide.md).

## Find a pool or start one

A pool is a set of independent Git clones called **rooms**. Start in the
pool directory your team gave you. If you're trying this out on Linux,
run the following in a scratch directory on a local filesystem.

```sh
git inn --pool ./team-pool pool create https://github.com/bazer/the-git-inn.git 3
cd team-pool
```

These three rooms all belong to one repository. For an existing set of
clones, see [registration and sync settings](pools.md). For a pool managed
by the Python client, start with the [import preview](migration.md).

Run `git inn status` to see which rooms are ready. Run `git inn pool` for
the repository names, paths and settings, even if a room is missing.
Neither command needs a booking.

## Choose a session

A session identifies one worker across shells. Codex supplies its thread
ID. In a regular terminal, choose a name that's unique in this pool.

```sh
export GIT_INN_SESSION=alice-1
```

Repeat the export in each new shell for this task. Give a second worker a
different name. A shared shell profile would give everyone the same booking.
Session names and tasks appear in status and history, so keep secrets out.

## Work in your room

```sh
git inn book "Fix the login page"
```

If the pool has several repositories, choose one when booking, for example
`git inn book "Fix the login page" --repo web`. The client remembers the
choice for the rest of the booking. It fetches the base branch by default.

```text
Booked repo-0 (claimed)
/work/team-pool/repo-0
```

Wait for `claimed`, then open **your printed path** in a terminal or editor.
For the example above, a new branch would start like this.

```sh
cd /work/team-pool/repo-0
git status --short --branch
git switch -c fix-login
```

Work and commit as usual. Other bookings use other rooms. A branch you
create here belongs to this clone. Push work you need in another clone.

## Come back later

In the pool directory or a registered clone, use `git inn room` to check
your branch and directory. It only looks up the current booking.
In a fresh shell, restore the session and run `git inn resume` to refresh
the booking. Open the directory it reports, even if the shell started in
another room. A stale booking still belongs to its original worker.

## Return the room

Commit your work on the task branch and check for untracked files.
Run the following inside the room once the working tree is clean.

```sh
git status --short --branch
git inn leave
```

Look for `free`. Git Inn can switch back to the base branch and leaves your
commits on the task branch. Stop working in that directory once returned.

If the return is blocked, the room stays booked. Check the reported cause
and follow [recovery steps](troubleshooting.md) with the same session.
For help with one command, try `git inn help book` or `git inn help pool create`.
