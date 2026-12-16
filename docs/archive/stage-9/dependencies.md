# Stage 9F — Bend dependencies

> Archived for [Stage 9](https://github.com/bazer/the-git-inn/tree/2475ea2214f0f674fb14dd01ba547b470a4f319c). See the [current guides](../../README.md) for usage.

The [installation guide](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#requirements) covers system tools.
These are the packages resolved by Bend 2.0.41 for `src/main.bend` in
[v0.6.0](https://github.com/bazer/the-git-inn/tree/v0.6.0) and after
the two independent pin changes in `24c5059`. The table lists published
versions and content hashes from the [Bend Hub](https://hub.bend-lang.com/api).
All package names below have the `bend-kit-` prefix.

| Package | Version | Content hash | License | Use |
| --- | --- | --- | --- | --- |
| process | 0.5.2.5 | `0xbce7c21ab5e884235ced466c8e5fe242` | Apache-2.0 | Previous |
| process | 0.6.0.0 | `0x8a70e484ba69c9c0d8a7bf246f460cfb` | Apache-2.0 | Adopted |
| tty | 0.1.0.3 | `0xd916b8d7dbe2b6ec06b01bff3ac75f31` | Apache-2.0 | Previous |
| tty | 0.2.0.0 | `0x8d5f1a30a3a3ca63c64b43b43f3bed41` | Apache-2.0 | Adopted |
| unicode | 0.1.0.0 | `0x6c784a08486e2e02415e89c5249e9e8a` | MIT-0¹ | Direct and via tty |
| unicode | 0.1.1.0 | `0x3ee417f8aab71bf27ceebed53a600d4e` | Apache-2.0 | Deferred |
| sqlite | 0.1.0.2 | `0x541e18196d74b5837e33acb4d6c3db64` | Apache-2.0 | Unchanged |
| bytes | 0.3.3.3 | `0x3f4d48cfd4df31741ee4b528a4e7773e` | Apache-2.0 | Via process |
| int | 0.2.0.0 | `0x4eed9d7ac6ece61523d747a9d804e4f0` | MIT-0¹ | Via bytes |

¹ No packaged LICENSE. Bend 2.0.41's `bend guide` specifies MIT-0 as the
default in this case.

The source pins direct imports by hash. Each version of process imports
bytes by version, and bytes imports int. Its separate proof files refer to
`bend-kit-lemmas@0.1.5.1` and `bend-mathlib@0.8.0.0`. Neither entered the
empty runtime cache. Both tty versions import unicode by version.
The three resolved name mappings are in `~/.bend/lib/names`. The bytes,
int and unicode modules used here are pure Bend.

## Decisions and rollback

- [Process](https://github.com/paymog/bend-kit/tree/main/process) now
  separates pure helpers into `pure.bend`. [Watch](../../../src/terminal/watch.bend)
  keeps using the process ID and signal polling in `process.bend`. Git
  subprocesses still use Base `Process.run`. Revert `09b9828` to restore
  the old process import.
- [TTY](https://github.com/paymog/bend-kit/tree/main/tty) moved terminal
  detection, dimensions and color policy to `os.bend`. The CLI, recovery
  messages and watch use it explicitly. Styling in `tty.bend` and
  [display](../../../src/terminal/display.bend) width calculations in `text.bend`
  remain pure. Both packages' C and JavaScript effect files are byte
  identical to their previous versions. Revert `24c5059` to restore the
  previous TTY API and imports.
- Both Unicode versions use Unicode 17 tables. The newer package adds
  NFKD, which this CLI does not use. Updating the direct import alone
  leaves tty on 0.1.0.0. A test build with both packages increased emitted
  JavaScript from 2,148,036 to 2,607,900 bytes. Keep grapheme segmentation
  and terminal width on the same tables. Revisit when tty updates its pin.
- [SQLite](https://github.com/paymog/bend-kit/tree/main/sqlite) was already
  at the latest published version reviewed. Its C and JavaScript effects
  load the system SQLite library dynamically. The JSON requirements and
  schema 5 remain unchanged.

When rolling back both changes, revert TTY first because the watch imports
are adjacent. Rebuild and rerun the terminal and fetch suites below.
Neither change needs a pool migration or an account-wide installation.

## Combined Stage 9 dependencies

The combined runtime at `01cfb5b` resolved eight package hashes in an
empty cache. The [helper changes](helpers.md) added the first
two packages below. The remaining packages appear only in the tests or
experiments. Neither optional executable is installed by `make install`.

| Package | Version | Content hash | License | Use |
| --- | --- | --- | --- | --- |
| bend-kit-files | 0.5.0.0 | `0x65df81c37d98f9197002df5c678ce535` | Apache-2.0 | Runtime file metadata, C and JavaScript effects, same bytes dependency as process |
| hhefesto-sha2 | 1.0.0.0 | `0x626ab1802f5b21fc5e2ae6566d88347a` | MIT | Pure SHA-256 compression, padding and formatting |
| bend-kit-property | 0.4.0.4 | `0xb5b63869b88da43e04bd5b1218a934c8` | Apache-2.0 | [Generated tests](properties.md), imports bytes and random |
| bend-kit-random | 0.2.0.0 | `0xc5b6d141e911e72477125ecdf280282e` | Apache-2.0 | Pure seeded generator in `random.bend` |
| cli | 0.3.1.0 | `0x5f5555443d1284553a2fd7c638a3b40a` | MIT | [CLI experiment](cli.md), pure `cli.bend` only |
| ezmcp | 0.5.0.0 | `0x244a8dc4388b93088fc9417f57a9eccb` | MIT | [Local MCP experiment](mcp.md), server and RPC modules only |
| ezjson | 1.5.0.0 | `0x597f8af3f77d8983aacfa076df42d235` | MIT | Pure JSON shared by the experiment and ezmcp |

Build the optional targets once online if they will be needed offline.
The installed client no longer spawns `sha256sum`. Full native status
and doctor use util-linux `setpriv` and coreutils `true` when available,
with [serial fallback](inspection.md#interruption).

## Cold and offline builds

Run the [measurement script](../../../tests/dependencies.sh) from the checkout
root. It needs the normal build tools, GNU time and Linux user and network
namespaces. Each invocation extracts a committed archive, reuses only the
toolchain and sets an empty temporary home. The second build removes the
executable and runs in a network namespace with no external interfaces.
The script also checks source and native version details offline.

```sh
bash tests/dependencies.sh v0.6.0
bash tests/dependencies.sh 24c5059
bash tests/dependencies.sh 01cfb5b
```

Single local measurements on Linux x86-64, Clang 23.1.7 and glibc 2.44
with default optimization. Peak RSS is the largest reported process,
not the sum of all build processes. Other jobs shared the machine, so
elapsed time includes contention.

| Archive | Cold seconds | Cold peak KiB | Offline seconds | Offline peak KiB | Native bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| v0.6.0 | 66.93 | 5,285,776 | 58.70 | 6,493,064 | 4,693,720 |
| 24c5059 | 88.85 | 5,578,772 | 78.86 | 6,245,796 | 4,693,712 |
| 01cfb5b | 79.51 | 6,698,600 | 86.29 | 6,608,912 | 4,780,136 |

Cold and offline SHA-256 digests matched within each of the two Stage 9
revisions. The combined binary grew by 86,416 bytes over v0.6.0. All three
revisions used the Linux loader, libc, libpthread, libm, libdl and
libgcc_s. The dynamically loaded SQLite library does not appear in
`ldd`. Watch still needs Linux `/proc`, `stty` and C development files
when run from source. The installed binary runs without Bend.

## Regression checks

```sh
make test verify demo mutation
make build
bash scripts/ci.sh source 0 1
make integration-native INN_TEST_REFERENCE="$PWD/tests/git-inn"
make check-version check-package sandbox
make integration SUITES=output
```

The source CI entry point emits JavaScript once for all suites. The
last command exercises the direct source launcher on a narrow terminal
and with redirected streams. Views cover fullwidth characters and an
emoji cluster at a truncation boundary. Watch covers resizing, Ctrl+C,
SIGINT, SIGTERM and terminal restoration after a failed refresh. Fetch
and migration fixtures cover subprocess failure, timeouts, upgrade,
rollback and cold restore with an active session.
