# Linux CI measurements

> Archived for [Stage 9](https://github.com/bazer/the-git-inn/tree/2475ea2214f0f674fb14dd01ba547b470a4f319c). See the [current guides](../../README.md) for usage.

## Stage 9 coverage

The proofs job runs [fixed-seed reservation histories](properties.md)
once alongside the existing model checks. The integration runners pick up
the new CLI, filesystem and inspection suites through the same list in
the Makefile. The [experiments job](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#reproduce-linux-ci) runs
alongside native integration. Both jobs verify the identity of the packaged
client from the build job. Experiments compile in separate targets, use
disposable pools and add no files to the release package.

On the shared Linux host, compiling and testing both experiments from a
populated Bend cache took 22.84 seconds with 8,712,868 KiB peak process
RSS. The installed client and the other CI jobs do not compile the MCP
server. This local measurement excludes toolchain and artifact downloads.

## Stage 7 baseline

[PR #33](https://github.com/bazer/the-git-inn/actions/runs/49151685780)
ran at `f192f02` on GitHub's Ubuntu 24.04.5 x86-64 image
`20261129.29.1`, runner 2.338.2. Timings use the first and last log
timestamps. Setup starts at the Linux action, checks at the Make step.
Totals include checkout and cleanup. The old logs omitted RAM, CPU count
and peak RSS. The new logs include all three.

| Job | Setup | Checks | Total |
| --- | ---: | ---: | ---: |
| [Source](https://github.com/bazer/the-git-inn/actions/runs/49151685780/job/151199772778) | 46 s | 3,992 s | 4,044 s |
| [Native](https://github.com/bazer/the-git-inn/actions/runs/49151685780/job/151199772962) | 42 s | 229 s | 275 s |
| [Proofs](https://github.com/bazer/the-git-inn/actions/runs/49151685780/job/151199773096) | 89 s | 6 s | 97 s |

The jobs consumed about 73.6 runner minutes in total. Source spent
489 s in integration, 363 s in sync and 359 s in migrations. The two
native compilations took 62 s each. The slowest native suites were views
(20 s, including two source comparisons) and watch (13 s).

## Local experiments

On a shared Linux x86-64 host with 24 logical CPUs and 62 GiB RAM,
`ef65653` has the same application and workflow as the baseline. Use
`/usr/bin/time -f '%e s %M KiB'` with [these commands](https://github.com/bazer/the-git-inn/blob/78a41b9948e00ad14cde1039a0dc46326fdb3110/docs/guide.md#reproduce-linux-ci).
Max RSS is the largest individual process in a command's tree. Concurrent
processes can consume more together. These measurements exclude tool setup.

| Experiment | Elapsed | Max RSS |
| --- | ---: | ---: |
| Original source, `make check-instructions` | 202.1 s | 2,589,780 KiB |
| Same suite after JS emission | 2.3 s | 65,172 KiB |
| All 18 suites after emission, two workers | 80.0 s | 129,836 KiB |
| All 18 suites after emission, four workers | 47.1 s | 138,376 KiB |
| Default native build | 64.6 s | 3,115,948 KiB |
| Original native integration and packaging, already built | 84.3 s | 2,503,248 KiB |
| Proofs, examples and mutations | 5.3 s | 202,812 KiB |

One JS emission took 6.9 s and 2,455,048 KiB. Running the three groups
separately took 25.9, 22.5 and 16.5 s including emission. Four concurrent
suites per runner keep the slow terminal and timeout fixtures from
serializing all tests. Three machines repeat setup and emission but bound
the waiting time. The native job took 47.8 s including the build, install
and package, identity took 31.1 s and proofs took 3.8 s. Load varied while
other builds shared the host.

## Coverage and isolation

`make list-suites` drives both runners. The [partition test](../../../tests/ci-shard.sh)
registers an extra suite, compares the full execution list, then makes
that suite fail and requires a nonzero result from the actual dispatcher.
The native job retains eight-way contention, crash, rollback, staged install,
cross-runtime output and packaging checks. The proof job also runs both
negative mutations. The source jobs reuse compiler output only within
a single verified checkout. Each CLI call has a separate process, working
directory, arguments, signals and exit status.

Bend and SQLite downloads took about two seconds together in the baseline
native job. Reusing the verified toolchain in each job avoids repeated
downloads per suite. Cross-run executable caches would introduce another
trust boundary. Each runner instead verifies its inputs and compiles only
what it needs. Publication uses a separate manual workflow.

## First hosted comparison

[PR #41 at `789ebfb`](https://github.com/bazer/the-git-inn/actions/runs/49266874858)
ran all six jobs on Ubuntu 24.04 x86-64 with four logical CPUs and
15.3–15.6 GiB RAM each. The same 18 suites passed on both backends.
Log timestamps span 56.5 s across runners, excluding queue time.
Summed job time was 4.5 runner minutes before any billing rounding.
Tool setup excludes checkout and the package availability check.
Times are seconds and peak process RSS is in KiB.

| Job | Setup | Checks | Total | Setup RSS | Checks RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| [source 3](https://github.com/bazer/the-git-inn/actions/runs/49266874858/job/151574784983) | 12.69 | 21.63 | 41.2 | 174,256 | 2,594,404 |
| [identity](https://github.com/bazer/the-git-inn/actions/runs/49266874858/job/151574785462) | 7.00 | 37.59 | 47.2 | 174,296 | 3,202,356 |
| [proofs](https://github.com/bazer/the-git-inn/actions/runs/49266874858/job/151574785494) | 29.75 | 4.66 | 42.5 | 1,138,008 | 177,452 |
| [source 2](https://github.com/bazer/the-git-inn/actions/runs/49266874858/job/151574785500) | 13.38 | 31.99 | 47.6 | 174,144 | 2,317,088 |
| [native](https://github.com/bazer/the-git-inn/actions/runs/49266874858/job/151574785568) | 8.85 | 40.58 | 55.5 | 174,276 | 3,098,020 |
| [source 1](https://github.com/bazer/the-git-inn/actions/runs/49266874858/job/151574785735) | 6.07 | 27.93 | 36.3 | 174,092 | 2,332,212 |

Setup varied from 6.1 to 13.4 s among the runtime runners. The subsequent
workflow starts the terminal suite first, overlaps package tests with
native integration within the four-worker limit and compiles verified
SQLite alongside the application. Its separate `sqlite setup` timing now
overlaps the `checks` interval. The identity job needs only Bend. To
reproduce this overlap in a fresh checkout, use `compiler-only` for setup,
put `.tools/bin` first on PATH and set `INN_BUILD_SQLITE=1` for the
native or source command. The proof job uses `kernel-only`.

## Combined Stage 8 checks

Across [the T3 change](https://github.com/bazer/the-git-inn/actions/runs/49267818825),
[terminal output](https://github.com/bazer/the-git-inn/actions/runs/49267855132),
[maintenance](https://github.com/bazer/the-git-inn/actions/runs/49267906180),
[release rehearsal](https://github.com/bazer/the-git-inn/actions/runs/49268128761)
and [policy changes](https://github.com/bazer/the-git-inn/actions/runs/49268308941),
the native job ranged from 47.6 to 67.1 s. The combined identity job took
40.8 to 63.1 s. Runner throughput, new tests and application size all vary.
These runs motivated two further changes.

- Test cold source identities and compile the native archive in separate
  jobs. Keep the checkout and archive identity assertions on both backends.
- Split native build, installation and packaging from integration. The second
  runner downloads a seven-day artifact from the same run. It compares
  the saved identity and the binary with the expected revision before the
  tests. The tar file preserves the executable bits. It contains the tested
  CLI, JS reference and SQLite tools. This adds a runner handoff to the
  critical path. No later workflow or release consumes these files.

With 22 suites, four source groups now run independently. Each gets the
same limit of four parallel suites. Long-running terminal and contention
tests start early within each group. On the shared local host, the split
native steps took 40.9 s and 19.4 s, including the SQLite build in the
first step. Scheduling, artifact transfer and machine load affect the
end-to-end time. A slow runner still has to finish every test.

### Hosted results for all 22 suites

[PR #47 at `8946982`](https://github.com/bazer/the-git-inn/actions/runs/49269181072)
ran on Ubuntu 24.04 x86-64 with four logical CPUs and 15.3–15.6 GiB per
runner. Each job finished in under a minute. The first runner started at
10:50:40 UTC and the last finished at 10:52:01 UTC on 2026-12-14. The
80.7 s interval includes the native handoff and excludes the initial queue.
The nine jobs used 6.0 runner minutes in total before rounding. Only the
native integration job finished below 30 s.

Times are seconds. The SQLite column overlaps checks, and its compiler
is included in the checks RSS. Both RSS columns show peak process KiB.
The native integration job reused the verified SQLite tools from its build.

| Job | Setup | SQLite | Checks | Total | Setup RSS | Checks RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [native-build](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151582694585) | 0.92 | 13.67 | 36.61 | 46.2 | 31,292 | 5,147,096 |
| [identity](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151582695035) | 0.85 | — | 30.32 | 36.0 | 30,944 | 4,193,924 |
| [source 2](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151582695079) | 0.81 | 5.60 | 39.29 | 48.0 | 30,940 | 4,104,724 |
| [proofs](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151582695119) | 39.39 | — | 6.52 | 48.9 | 1,138,700 | 176,932 |
| [source 1](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151582695150) | 0.94 | 10.04 | 25.03 | 32.0 | 30,864 | 4,125,240 |
| [source 4](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151582695236) | 1.12 | 4.24 | 32.80 | 36.1 | 31,056 | 4,110,892 |
| [source 3](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151582695291) | 1.50 | 9.72 | 33.35 | 37.7 | 31,220 | 4,091,280 |
| [archive](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151582695412) | 0.86 | — | 40.97 | 48.3 | 30,900 | 5,374,400 |
| [native](https://github.com/bazer/the-git-inn/actions/runs/49269181072/job/151583214971) | 0.88 | — | 18.77 | 28.4 | 31,200 | 99,820 |

Cold compiler memory grew with the application. In a separate local run
of the combined terminal suite, recompiling for each call took 368.5 s
and peak process RSS reached 4,740,904 KiB. Emitting JS once keeps those
compiler instances out of the contention tests. The source contention suite
still launches eight claims in pairs, each in a fresh process.
