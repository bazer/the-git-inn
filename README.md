# 🛎️ The Git Inn

*A Bend & Breakfast for Git clones.*

The Git Inn lets developers and coding agents work in parallel in a pool of
local Git clones. Each clone is a **room**. Book a clean room, work on a
branch and return it. Your branches and commits stay in the clone.

If two agents ask for the last available room, only one gets it.
The Git Inn runs on Linux without a server or background process.

**Experimental.** Try it with independent clones on a local filesystem.
Use each clone with only one pool manager.

## Get started

[Install The Git Inn 0.8.0](docs/installation.md) to follow this example.
Upgrading from 0.7.0? [Update your scripts](docs/releases/v0.8.0.md#moving-from-070)
and [back up your pool](docs/installation.md#upgrade-an-existing-pool) first.

Start in your pool directory, or create a pool with three rooms.

<!-- quickstart: create -->
```sh
git inn --pool ./team-pool pool create https://github.com/bazer/the-git-inn.git 3
cd team-pool
```

Codex supplies a session ID automatically. In a regular terminal, choose
a unique name for this worker and reuse it across shells.

<!-- quickstart: session -->
```sh
export GIT_INN_SESSION=alice-1
```

## Book a room

<!-- quickstart: book -->
```sh
git inn book "Fix the login page"
```

```text
Booked repo-0 (claimed)
/work/team-pool/repo-0
```

Open the path printed by `book` and start a branch. Your path may differ.

<!-- quickstart: work -->
```sh
cd /work/team-pool/repo-0
git switch -c fix-login
```

Commit your changes, then return the room. Look for `free` in the reply.

<!-- quickstart: leave -->
```sh
git inn leave
```

## Find your way around

| Question | Command |
| --- | --- |
| Where am I working? | `git inn room` |
| What's available? | `git inn status` |
| What's configured? | `git inn pool` |

Use `git inn resume` in a fresh shell, `git inn instructions` to set up
agents and `git inn help commands` for the full command list.

[Getting started](docs/getting-started.md) · [Guides](docs/README.md) ·
[Release notes](docs/releases/v0.8.0.md) · [Contributing](CONTRIBUTING.md)

[MIT](LICENSE) © 2026 Sebastian Öberg

*Please leave your room as you would like to find it.*
