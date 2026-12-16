# Stage 9E — One MCP process per worker

> Archived for [Stage 9](https://github.com/bazer/the-git-inn/tree/2475ea2214f0f674fb14dd01ba547b470a4f319c). See the [current guides](../../README.md) for usage.

[Issue #52](https://github.com/bazer/the-git-inn/issues/52) explores a local
stdio interface for a trusted launcher. Use only disposable, current-schema
pools and trusted local clones. The normal CLI, installation and T3 settings
are unchanged.

## Run the experiment

Install the [build requirements](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#requirements), Python 3 and the
SQLite CLI. Run `make check-mcp` from the repository root. This builds the
native CLI for setup and recovery, builds the server separately and runs
[the fixture](../../../tests/mcp.py).
For the server alone, run `make build-mcp`. Start one child per worker with
private stdin and stdout pipes. For example, a launcher that independently
assigned session `red` in the canonical pool below could run

```sh
./experiments/mcp/serve --pool '/work/test pool' --repo backend --session red
```

The order is fixed. Omit all other arguments for read-only use. Only after
authorizing **all three** session actions for this worker, append
`--allow-mutations 'Review change 42'`. The task is fixed for booking and
repeat booking. As in the CLI, resume and return are scoped by session and
repository. A task name provides no authentication. Arguments may be visible
to other local processes. Keep secrets out of them.

The launcher must verify which worker owns the session, keep the pipes
private and terminate the process before reassigning the session. Never
share it as a project server or let the caller choose launch arguments.
Session names are public. A process with direct access to the private pool
already has access to its credentials. This adds no protection against such
a process. Without a trusted binding, do not start a server, even for reads.
The server ignores ambient pool and session selection, pins the pool ID at
startup and checks it on every call. It never accepts a caller's token.

## Protocol and scope

Send one UTF-8 JSON-RPC object per line, including a final LF, at most
65,536 bytes including LF. Use Linux pipes. Opening `/dev/stdin` does not
support socket pairs. This prototype handles single messages only, even
for MCP 2025-03-26. Start a new [handshake](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle)
on every connection, including recovery after a lost reply.

1. Send an `initialize` request with a nonblank string `protocolVersion`,
   a `capabilities` object and a `clientInfo` object with nonblank string
   `name` and `version` fields. The worker accepts 2025-03-26, 2025-06-18
   and 2025-11-25. For other versions it proposes 2025-11-25. Check the
   reply and disconnect if the selected version is unsupported.
2. Send `notifications/initialized` without an ID. Omit `params` or send
   an object containing only optional `_meta`.
3. List or call tools. For 2025-03-26, read the JSON text content block.
   Later revisions also include `structuredContent`.

A `ping` request works in every phase and leaves the handshake unchanged.
Early tool requests and repeated initialization requests fail with
`-32600`. Invalid initialization parameters return `-32602` and allow a
corrected request. Early or repeated initialized notifications have no
effect. For example, send these frames in order, waiting for each request
reply before continuing.

```json
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"fixture","version":"1"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"current_room","arguments":{}}}
```

All tools take zero arguments. Omit `arguments` or send an empty object.
The worker accepts an optional `params._meta` object, including a string
or numeric `progressToken`. It ignores metadata, sends no progress updates
and never uses metadata to select a worker or supply arguments. Other
call parameters beyond `name`, `arguments` and `_meta` are rejected.
Only protocol frames go to stdout. Request IDs are echoed, so keep them public. Tool
failures expose an allowlisted code or `operation_failed`. Inspect details
privately through the CLI.

| Tool | Result |
| --- | --- |
| `current_room` | The exact [room snapshot](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#finding-the-active-checkout), including the verified path. |
| `checkout_target` | Stage 10D [topic target](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/t3.md#private-worker-handoff) with the room fields and local commit ID in `head`. |
| `pool_status` | Checkout name, claimed state and branch from that same validation. |
| `pool_maintenance` | A verified claimed checkout is reserved and has no cleanup candidates. |
| `book_room` | Book or repeat the launcher's task. Returns only claimed state. |
| `resume_room` | Refresh the existing session heartbeat. Returns only claimed state. |
| `leave_room` | Attempt the normal return, including any configured Git synchronization. Returns only free state on success. |

The read tools never enumerate peers, scan free branches or count locks.
They all fail without a unique, current, verified claim. They use
[Room.run](../../../src/application/room.bend). Writes call the existing
[session service](../../../src/application/sessions.bend) with its normal locks,
ownership checks and recovery behavior. No lease payload leaves the service
adapter. After a lost booking reply, reconnect with the same binding and
task and repeat the booking. Recheck `current_room` before using any path.
A stale heartbeat requires separate ownership verification before resume.
A blocked return retains the lease. Verify the previous processes have
stopped, preserve work, resolve the cause and use explicit
[CLI recovery](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#recovery) with the same pool and session.
There is no retry tool.

## Dependencies and routing

The [server](../../../experiments/mcp/main.bend) imports `src/server.bend` and
`src/rpc.bend` from ezmcp 0.5.0.0 at
`0x244a8dc4388b93088fc9417f57a9eccb`. These use Base and ezjson 1.5.0.0
(`0x597f8af3f77d8983aacfa076df42d235`). The full facade and its I/O module
also bring in ezhttp 0.26.0.0 with DNS, wire and TLS effects. The narrower
imports avoid those dependencies. Bend 2.0.41 overflowed its compiler stack
generating native code for the combined server. The separate target emits
JavaScript from Bend and the launcher uses Bend's bundled Bun as in the
source CI tests. No generated files are committed.

[T3 routing](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/t3.md) still requires manual selection. Project configuration
does not establish worker identity. A room result cannot route built-in
PR creation or change the Diff pane. Compare the canonical folder, branch
and commit with the booked clone, select that repository separately for
each action, or use explicit local Git and verify the published head on the
forge. Stop if the match is uncertain.
