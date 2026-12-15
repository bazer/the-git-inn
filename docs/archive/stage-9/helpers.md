# Stage 9C — Filesystem probes and SHA-256

> Archived for [Stage 9](https://github.com/bazer/the-git-inn/tree/2475ea2214f0f674fb14dd01ba547b470a4f319c). See the [current guides](../../README.md) for usage.

## Native measurements

The table compares optimized builds before and after the helper changes
on Linux 7.3.8 with Git 2.56.1, SQLite 3.55.0 and Bend 2.0.41. The baseline was
`88831ef`, whose runtime sources, Makefile, scripts and version match
[v0.6.0](https://github.com/bazer/the-git-inn/tree/v0.6.0). The second
build was the isolated helper change at `db06604`.

| Operation | Children before → after | Median ms before → after | Additional executables after |
| --- | ---: | ---: | --- |
| Setup | 93 → 77 | 138.68 → 121.84 | find, mkdir, mktemp, mv, sh, git-upload-pack |
| Book | 74 → 64 | 127.45 → 123.90 | find, flock, sh, git-upload-pack |
| Resume | 13 → 8 | 18.17 → 12.64 | none |
| Leave | 26 → 20 | 37.90 → 35.93 | find |
| Doctor with `--sandbox` | 22 → 15 | 23.27 → 23.03 | flock |

Every row also ran `env`, `git`, `realpath`, `stat` and `test`. Before the
change, all except resume also ran `sha256sum`. The number of `test`
invocations fell from 24 to 12, 10 to 5, 9 to 4, 9 to 4 and 15 to 9
respectively. These are observed paths through a clean one-room pool.
Other branches, hooks, transports, time zones and recovery can need more
tools. See [sandbox permissions](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/sandbox.md#host-permissions) for read,
write and network access. No new filesystem permissions are needed.

### Combined client

The same fixture at `01cfb5b` also includes [bounded inspection](inspection.md).
Setup now uses one extra child to check `setpriv` support before its
final view. The per-probe guard replaces itself with Git through `env`.
All other child counts match the standalone helper branch. No operation
ran `sha256sum`.

| Operation | Children | Median ms |
| --- | ---: | ---: |
| Setup | 78 | 133.86 |
| Book | 64 | 120.18 |
| Resume | 8 | 13.26 |
| Leave | 20 | 36.76 |
| Doctor with `--sandbox` | 15 | 19.51 |

### Reproduction

Run the [benchmark](../../../tests/helpers-benchmark.py) once per binary with
Python 3 and strace on Linux. It uses independent disposable pools, a local
bare remote, explicit pool paths, default on-claim sync and no worktree
changes. Each operation has one warmup, ten untraced wall-clock samples
and a separate process trace. Counts include descendants and exclude
threads and the CLI itself. The executable histogram includes the CLI and
counts successful execs separately, since `flock -F` and `env` can replace
their own process. Timings on a shared host vary. Small differences,
especially for diagnostics, are inconclusive.

```sh
python3 tests/helpers-benchmark.py /absolute/path/to/git-inn-0.6.0
python3 tests/helpers-benchmark.py ./bin/git-inn
```

## Compatibility

[Digest](../../../src/application/digest.bend) uses hhefesto-sha2 1.0.0.0
(MIT) for compression, padding and lowercase hexadecimal output. The
one-shot list implementation overflowed the source runtime stack on a
65,536-byte probe. The client encodes Unicode scalars as UTF-8 and feeds
one block at a time, keeping only a partial block between calls. It adds
no newline and preserves combining marks and line endings. The importer
still reads the document once and hashes the same string it parses.
Remote normalization and session selection are unchanged.

[Helper tests](../../../tests/helpers.sh) compare against GNU sha256sum at
55–56, 63–65, 119–120 and 127–129 bytes and at 1 MiB. A four-byte scalar
crosses a block boundary. Both native and emitted JavaScript clients
reopened baseline pools, repeated a booking with its original lock inode
and reservation, checked the remote and recognized an existing import.
To repeat with a separate 0.6.0 executable, set `INN_TEST_060` to its
absolute path when running `make check-helpers CLI=./bin/git-inn` or
`make check-helpers CLI=./git-inn`. The default fixture uses the client
under test for both steps.

## Filesystem boundaries

Bend Base provides file handles and exclusive creation, but opening a
path cannot classify it without side effects. [Git.test](../../../src/git/local.bend)
uses bend-kit-files 0.5.0.0 (Apache-2.0) for existence, regular-file and
directory probes. Its stat follows links and reports failure for missing
targets. It lacks the other metadata and operations needed here.

- Keep `test -L`, `-O` and `-w` for links, effective ownership and access.
  Keep `stat` for mode 0700 and device/inode checks, and `realpath -e/-m`
  for canonicalization, including missing destinations.
- Keep `mkdir` with explicit modes, private staging under the pool with
  `mktemp`, and `mv -Tn` with a staging-path recheck. Plain rename can
  overwrite an existing destination. [Expansion tests](../../../tests/expand.sh)
  cover concurrent writers and interrupted publication.
- Keep `find` for directory scans and `flock` for the lifetime of Git
  mutations, including when the client dies. SQLite gates and persistent
  session lock files retain their existing lifetimes. Batched time-zone
  conversion still uses GNU date.

The native integration suite, JavaScript CI suite, direct source launcher
sandbox diagnosis, BendTT verification and [isolated trial](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/sandbox.md)
passed. The sandbox fixture also checks local diagnosis with a minimal
PATH that omits sha256sum.
